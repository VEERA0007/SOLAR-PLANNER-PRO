import 'dart:convert';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:http/http.dart' as http;

class CloudOtpResponse {
  final bool ok;
  final String message;
  final int resendCooldownSeconds;
  const CloudOtpResponse({
    required this.ok,
    required this.message,
    this.resendCooldownSeconds = 0,
  });
}

class CloudOtpVerifyResponse {
  final bool ok;
  final String proof;
  final String error;
  const CloudOtpVerifyResponse({
    required this.ok,
    this.proof = '',
    this.error = '',
  });
}

class LaptopExchangeResponse {
  final bool ok;
  final bool offline;
  final String error;
  final String sessionToken;
  final Map<String, dynamic> session;
  final String legacyTicketHash;

  const LaptopExchangeResponse({
    required this.ok,
    this.offline = false,
    this.error = '',
    this.sessionToken = '',
    this.session = const {},
    this.legacyTicketHash = '',
  });
}

enum CentralSessionValidationStatus { valid, invalid, unreachable }

class CentralSessionValidationResult {
  final CentralSessionValidationStatus status;
  final Map<String, dynamic> session;
  final String error;

  const CentralSessionValidationResult({
    required this.status,
    this.session = const {},
    this.error = '',
  });
}

/// Shared Cloud OTP + Unified Laptop Auth client for Solar Planner Pro (`appId: planner-pro`).
/// Never embeds SMS keys or Ed25519 signing keys; communicates with Cloudflare Worker & port 3001 laptop server.
class CloudOtpService {
  static const String appId = 'planner-pro';

  /// Optional compile-time override passed via `--dart-define=CLOUD_OTP_URL=https://...workers.dev`.
  static const String kDefaultCloudOtpUrl = String.fromEnvironment(
    'CLOUD_OTP_URL',
    defaultValue: '',
  );

  static const String prefCentralTokenKey = 'pro_central_session_token_v1';
  static const String prefCentralExpiresMsKey = 'pro_central_session_expires_ms_v1';
  static const String prefOfflineGraceMsKey = 'pro_offline_grace_until_ms_v1';

  static String cleanUrl(String raw) {
    final t = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (t.isEmpty) return '';
    if (t.startsWith('http://') || t.startsWith('https://')) return t;
    return 'https://$t';
  }

  static String resolveEffectiveCloudOtpUrl(String configuredUrl) {
    final c = cleanUrl(configuredUrl);
    if (c.isNotEmpty) return c;
    return cleanUrl(kDefaultCloudOtpUrl);
  }

  static String deviceIdLabel() {
    if (kIsWeb) return 'pro_flutter_web';
    return 'pro_${defaultTargetPlatform.name}';
  }

  static Map<String, dynamic>? _tryJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<({bool ok, String message})> checkHealth(String rawCloudOtpUrl) async {
    final base = resolveEffectiveCloudOtpUrl(rawCloudOtpUrl);
    if (base.isEmpty) {
      return (ok: false, message: 'Cloud OTP Worker URL is not configured.');
    }
    try {
      final r = await http
          .get(Uri.parse('$base/health'), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      final m = _tryJsonMap(r.body);
      if (r.statusCode == 200 && m?['ok'] == true) {
        return (ok: true, message: 'Cloud OTP Worker /health is ONLINE.');
      }
      return (ok: false, message: 'Worker returned HTTP ${r.statusCode}.');
    } catch (_) {
      return (ok: false, message: 'Could not reach Cloud OTP Worker.');
    }
  }

  static Future<CloudOtpResponse> requestOtp({
    required String cloudOtpUrl,
    required String mobile,
  }) async {
    final base = resolveEffectiveCloudOtpUrl(cloudOtpUrl);
    if (base.isEmpty) {
      return const CloudOtpResponse(ok: false, message: 'Cloud OTP URL is not configured.');
    }
    try {
      final r = await http
          .post(
            Uri.parse('$base/auth/request-otp'),
            headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'appId': appId, 'mobile': mobile}),
          )
          .timeout(const Duration(seconds: 12));
      final m = _tryJsonMap(r.body);
      if (r.statusCode >= 200 && r.statusCode < 300 && m?['ok'] == true) {
        return CloudOtpResponse(
          ok: true,
          message: (m?['message'] as String?) ?? 'If registered, a 6-digit OTP has been sent.',
          resendCooldownSeconds: (m?['resendCooldownSeconds'] as num?)?.toInt() ?? 60,
        );
      }
      return CloudOtpResponse(
        ok: false,
        message: (m?['error'] as String?) ?? (m?['message'] as String?) ?? 'Unable to send OTP.',
        resendCooldownSeconds: (m?['retryAfterSeconds'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return const CloudOtpResponse(
        ok: false,
        message: 'Cloud OTP service unreachable. Check internet connection.',
      );
    }
  }

  static Future<CloudOtpResponse> resendOtp({
    required String cloudOtpUrl,
    required String mobile,
  }) async {
    final base = resolveEffectiveCloudOtpUrl(cloudOtpUrl);
    if (base.isEmpty) {
      return const CloudOtpResponse(ok: false, message: 'Cloud OTP URL is not configured.');
    }
    try {
      final r = await http
          .post(
            Uri.parse('$base/auth/resend-otp'),
            headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'appId': appId, 'mobile': mobile}),
          )
          .timeout(const Duration(seconds: 12));
      final m = _tryJsonMap(r.body);
      if (r.statusCode >= 200 && r.statusCode < 300 && m?['ok'] == true) {
        return CloudOtpResponse(
          ok: true,
          message: (m?['message'] as String?) ?? 'A fresh 6-digit OTP has been sent.',
          resendCooldownSeconds: (m?['resendCooldownSeconds'] as num?)?.toInt() ?? 60,
        );
      }
      return CloudOtpResponse(
        ok: false,
        message: (m?['error'] as String?) ?? (m?['message'] as String?) ?? 'Please wait before resending.',
        resendCooldownSeconds: (m?['retryAfterSeconds'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return const CloudOtpResponse(
        ok: false,
        message: 'Cloud OTP service unreachable. Check internet connection.',
      );
    }
  }

  static Future<CloudOtpVerifyResponse> verifyOtp({
    required String cloudOtpUrl,
    required String mobile,
    required String otp,
  }) async {
    final base = resolveEffectiveCloudOtpUrl(cloudOtpUrl);
    if (base.isEmpty) {
      return const CloudOtpVerifyResponse(ok: false, error: 'Cloud OTP URL is not configured.');
    }
    try {
      final r = await http
          .post(
            Uri.parse('$base/auth/verify-otp'),
            headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'},
            body: jsonEncode({'appId': appId, 'mobile': mobile, 'otp': otp}),
          )
          .timeout(const Duration(seconds: 12));
      final m = _tryJsonMap(r.body);
      final proof = m?['proof'];
      if (r.statusCode >= 200 && r.statusCode < 300 && m?['ok'] == true && proof is String && proof.isNotEmpty) {
        return CloudOtpVerifyResponse(ok: true, proof: proof);
      }
      return CloudOtpVerifyResponse(
        ok: false,
        error: (m?['error'] as String?) ?? 'Invalid or expired OTP.',
      );
    } catch (_) {
      return const CloudOtpVerifyResponse(
        ok: false,
        error: 'Could not verify OTP with Cloud OTP service.',
      );
    }
  }

  static Future<LaptopExchangeResponse> exchangeProof({
    required String serverUrl,
    required String proof,
    required String requestedRole,
  }) async {
    final base = cleanUrl(serverUrl);
    if (base.isEmpty) {
      return const LaptopExchangeResponse(
        ok: false,
        offline: true,
        error: 'Mobile OTP verified, but the main laptop backend is unreachable. Connect to your laptop server to finish sign-in.',
      );
    }
    try {
      final r = await http
          .post(
            Uri.parse('$base/api/auth/otp-exchange'),
            headers: const {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'X-App-Id': appId,
            },
            body: jsonEncode({
              'appId': appId,
              'proof': proof,
              'role': requestedRole,
              'deviceId': deviceIdLabel(),
            }),
          )
          .timeout(const Duration(seconds: 12));
      final m = _tryJsonMap(r.body);
      final token = m?['sessionToken'];
      final sess = m?['session'];
      if (r.statusCode == 200 && m?['ok'] == true && token is String && token.isNotEmpty && sess is Map) {
        return LaptopExchangeResponse(
          ok: true,
          sessionToken: token,
          session: sess.cast<String, dynamic>(),
          legacyTicketHash: (m?['legacyTicketHash'] as String?) ?? '',
        );
      }
      return LaptopExchangeResponse(
        ok: false,
        offline: false,
        error: (m?['error'] as String?) ?? 'Main laptop server declined sign-in.',
      );
    } catch (_) {
      return const LaptopExchangeResponse(
        ok: false,
        offline: true,
        error: 'Mobile OTP verified, but the main laptop backend is currently unreachable. Connect to your laptop server to complete sign-in.',
      );
    }
  }

  static Future<CentralSessionValidationResult> validateSession({
    required String serverUrl,
    required String sessionToken,
  }) async {
    final base = cleanUrl(serverUrl);
    if (base.isEmpty || sessionToken.isEmpty) {
      return const CentralSessionValidationResult(
        status: CentralSessionValidationStatus.unreachable,
      );
    }
    try {
      final r = await http
          .post(
            Uri.parse('$base/api/auth/session/validate'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $sessionToken',
              'X-App-Id': appId,
            },
            body: jsonEncode({'appId': appId}),
          )
          .timeout(const Duration(seconds: 8));
      final m = _tryJsonMap(r.body);
      if (r.statusCode == 401 || r.statusCode == 403) {
        return CentralSessionValidationResult(
          status: CentralSessionValidationStatus.invalid,
          error: (m?['error'] as String?) ?? 'Session revoked or expired on main laptop server.',
        );
      }
      final sess = m?['session'];
      if (r.statusCode == 200 && m?['ok'] == true && sess is Map) {
        return CentralSessionValidationResult(
          status: CentralSessionValidationStatus.valid,
          session: sess.cast<String, dynamic>(),
        );
      }
      return const CentralSessionValidationResult(
        status: CentralSessionValidationStatus.unreachable,
      );
    } catch (_) {
      return const CentralSessionValidationResult(
        status: CentralSessionValidationStatus.unreachable,
      );
    }
  }

  static Future<void> logoutSession({
    required String serverUrl,
    required String sessionToken,
  }) async {
    final base = cleanUrl(serverUrl);
    if (base.isEmpty || sessionToken.isEmpty) return;
    try {
      await http
          .post(
            Uri.parse('$base/api/auth/logout'),
            headers: {
              'Authorization': 'Bearer $sessionToken',
              'X-App-Id': appId,
            },
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> fetchSyncStatus({
    required String serverUrl,
    required String adminToken,
  }) async {
    final base = cleanUrl(serverUrl);
    if (base.isEmpty || adminToken.isEmpty) return null;
    try {
      final r = await http
          .get(
            Uri.parse('$base/api/central-auth/sync-status'),
            headers: {
              'Authorization': 'Bearer $adminToken',
              'Accept': 'application/json',
              'X-App-Id': appId,
            },
          )
          .timeout(const Duration(seconds: 10));
      final m = _tryJsonMap(r.body);
      if (r.statusCode == 200 && m?['ok'] == true && m?['status'] is Map) {
        return (m!['status'] as Map).cast<String, dynamic>();
      }
    } catch (_) {}
    return null;
  }

  static Future<({bool ok, String message, Map<String, dynamic>? status})> triggerD1SyncNow({
    required String serverUrl,
    required String adminToken,
    bool forceFull = true,
  }) async {
    final base = cleanUrl(serverUrl);
    if (base.isEmpty || adminToken.isEmpty) {
      return (ok: false, message: 'Server URL and Admin unlock required.', status: null);
    }
    try {
      final r = await http
          .post(
            Uri.parse('$base/api/central-auth/sync-now'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $adminToken',
              'X-App-Id': appId,
            },
            body: jsonEncode({'forceFull': forceFull}),
          )
          .timeout(const Duration(seconds: 15));
      final m = _tryJsonMap(r.body);
      final status = m?['status'] is Map ? (m!['status'] as Map).cast<String, dynamic>() : null;
      if (r.statusCode == 200 && m?['ok'] == true) {
        return (
          ok: true,
          message: 'Synced ${m?['synced'] ?? 0} eligible user(s) to Cloud D1 (${m?['pending'] ?? 0} pending).',
          status: status,
        );
      }
      return (
        ok: false,
        message: (m?['error'] as String?) ?? 'D1 sync failed.',
        status: status,
      );
    } catch (_) {
      return (ok: false, message: 'Could not reach laptop server for D1 sync.', status: null);
    }
  }
}
