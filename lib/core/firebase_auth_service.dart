import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'firebase_auth_loopback_web.dart'
    if (dart.library.io) 'firebase_auth_loopback_io.dart';
import 'firebase_config.dart';
import 'fleet.dart';

/// Authenticated Firebase Cloud user session for SOLAR PLANNER PRO.
class FirebaseAuthUser {
  final String uid;
  final String email;
  final String displayName;
  final bool emailVerified;
  final String idToken;
  final String refreshToken;
  final int expiresAtMs;

  const FirebaseAuthUser({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.emailVerified,
    required this.idToken,
    required this.refreshToken,
    required this.expiresAtMs,
  });

  bool get isExpired =>
      DateTime.now().millisecondsSinceEpoch >= (expiresAtMs - 120000);

  bool get canWriteFirestore =>
      uid.isNotEmpty && idToken.isNotEmpty && emailVerified;

  bool get isAdmin =>
      emailVerified &&
      email.toLowerCase().trim() == FirebaseAppConfig.adminEmail;

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'email': email,
        'displayName': displayName,
        'emailVerified': emailVerified,
        'idToken': idToken,
        'refreshToken': refreshToken,
        'expiresAtMs': expiresAtMs,
      };

  factory FirebaseAuthUser.fromJson(Map<String, dynamic> j) => FirebaseAuthUser(
        uid: (j['uid'] ?? '').toString(),
        email: (j['email'] ?? '').toString(),
        displayName: (j['displayName'] ?? '').toString(),
        emailVerified: (j['emailVerified'] as bool?) ?? false,
        idToken: (j['idToken'] ?? '').toString(),
        refreshToken: (j['refreshToken'] ?? '').toString(),
        expiresAtMs: (j['expiresAtMs'] as num?)?.toInt() ?? 0,
      );
}

class FirebaseAuthResult {
  final bool ok;
  final FirebaseAuthUser? user;
  final String message;

  const FirebaseAuthResult({
    required this.ok,
    this.user,
    required this.message,
  });
}

/// Cross-platform Firebase Authentication service for SOLAR PLANNER PRO.
/// Supports:
/// 1. Google Sign-In via the PRO server `/firebase-auth-bridge` (works across Windows, Android, iOS, Web).
/// 2. Direct Firebase Email/Password sign-in & sign-up (works even when offline from the PRO server).
/// 3. Encrypted refresh-token persistence via [CredStore] with silent token renewal.
class FirebaseAuthService {
  static const String _storageKey = 'fb_cloud_session_v1';

  static String _randomSessionId() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-';
    final rng = Random.secure();
    return List<String>.generate(32, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  static Future<void> _persist(FirebaseAuthUser user) async {
    await CredStore.save(_storageKey, jsonEncode(user.toJson()));
  }

  static Future<void> signOut() async {
    await CredStore.delete(_storageKey);
  }

  /// Restores a previously signed-in Firebase Cloud session on startup and silently
  /// refreshes the ID token if it is expired.
  static Future<FirebaseAuthUser?> restoreSession() async {
    final raw = await CredStore.read(_storageKey);
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final saved = FirebaseAuthUser.fromJson(decoded.cast<String, dynamic>());
      if (saved.uid.isEmpty) return null;
      if (!saved.isExpired && saved.idToken.isNotEmpty) {
        return saved;
      }
      if (saved.refreshToken.isNotEmpty) {
        final refreshed = await refreshSession(saved);
        return refreshed ?? saved;
      }
      return saved;
    } catch (_) {
      return null;
    }
  }

  /// Ensures we have a fresh, unexpired Firebase ID token before making Firestore writes.
  static Future<FirebaseAuthUser?> ensureFreshSession(FirebaseAuthUser? current) async {
    if (current == null) return null;
    if (!current.isExpired && current.idToken.isNotEmpty) return current;
    if (current.refreshToken.isEmpty) return current;
    return await refreshSession(current) ?? current;
  }

  /// Exchanges a Firebase refresh token for a fresh 1-hour ID token via Google SecureToken API.
  static Future<FirebaseAuthUser?> refreshSession(FirebaseAuthUser current) async {
    if (current.refreshToken.trim().isEmpty) return null;
    try {
      final resp = await http
          .post(
            FirebaseAppConfig.refreshTokenUri(),
            headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'grant_type': 'refresh_token',
              'refresh_token': current.refreshToken,
            },
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body);
      if (body is! Map) return null;
      final idToken = (body['id_token'] ?? '').toString().trim();
      final refreshToken = (body['refresh_token'] ?? current.refreshToken).toString().trim();
      final expiresInSec = int.tryParse((body['expires_in'] ?? '3600').toString()) ?? 3600;
      if (idToken.isEmpty) return null;

      final verified = await lookupAccount(idToken, refreshToken: refreshToken, expiresInSec: expiresInSec);
      if (verified != null) {
        await _persist(verified);
        return verified;
      }

      final updated = FirebaseAuthUser(
        uid: (body['user_id'] ?? current.uid).toString(),
        email: current.email,
        displayName: current.displayName,
        emailVerified: current.emailVerified,
        idToken: idToken,
        refreshToken: refreshToken,
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + expiresInSec * 1000,
      );
      await _persist(updated);
      return updated;
    } catch (_) {
      return null;
    }
  }

  /// Calls Firebase Identity Toolkit `accounts:lookup` to verify `uid`, `email`, and `emailVerified`.
  static Future<FirebaseAuthUser?> lookupAccount(
    String idToken, {
    String refreshToken = '',
    int expiresInSec = 3600,
  }) async {
    if (idToken.trim().isEmpty) return null;
    try {
      final resp = await http
          .post(
            FirebaseAppConfig.accountsLookupUri(),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'idToken': idToken}),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body);
      if (body is! Map || body['users'] is! List || (body['users'] as List).isEmpty) {
        return null;
      }
      final u = ((body['users'] as List).first as Map).cast<String, dynamic>();
      final uid = (u['localId'] ?? '').toString().trim();
      if (uid.isEmpty) return null;
      return FirebaseAuthUser(
        uid: uid,
        email: (u['email'] ?? '').toString().trim(),
        displayName: (u['displayName'] ?? '').toString().trim(),
        emailVerified: (u['emailVerified'] as bool?) ?? false,
        idToken: idToken,
        refreshToken: refreshToken,
        expiresAtMs: DateTime.now().millisecondsSinceEpoch + expiresInSec * 1000,
      );
    } catch (_) {
      return null;
    }
  }

  /// Signs in with Google using the PRO server's `/firebase-auth-bridge` helper page
  /// and receives the verified Firebase session automatically via loopback or relay polling.
  static Future<FirebaseAuthResult> signInWithGoogleViaBridge({
    required String serverBaseUrl,
    Duration timeout = const Duration(minutes: 2),
  }) async {
    final cleanBase = serverBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanBase.isEmpty) {
      return const FirebaseAuthResult(
        ok: false,
        message: 'Connect the SOLAR PLANNER PRO server first (or use Email/Password below).',
      );
    }

    final sessionId = _randomSessionId();
    final loopback = LoopbackAuthReceiver();
    final callbackUrl = await loopback.start(sessionId);

    try {
      final qp = <String, String>{'session': sessionId};
      if (callbackUrl.isNotEmpty) qp['callback'] = callbackUrl;
      final bridgeUri = Uri.parse('$cleanBase/firebase-auth-bridge').replace(queryParameters: qp);

      final launched = await launchUrl(bridgeUri, mode: LaunchMode.externalApplication);
      if (!launched) {
        await loopback.close();
        return const FirebaseAuthResult(
          ok: false,
          message: 'Could not open browser for Google Sign-In.',
        );
      }

      Map<String, dynamic>? payload;
      final deadline = DateTime.now().add(timeout);

      // Listen for instant loopback callback on native platforms
      Map<String, dynamic>? loopbackPayload;
      unawaited(loopback.result.then((v) {
        if (v != null) loopbackPayload = v;
      }));

      final pollUri = Uri.parse('$cleanBase/api/firebase-auth/poll')
          .replace(queryParameters: {'session': sessionId});

      while (DateTime.now().isBefore(deadline)) {
        if (loopbackPayload != null) {
          payload = loopbackPayload;
          break;
        }
        try {
          final pollResp = await http.get(pollUri).timeout(const Duration(seconds: 5));
          if (pollResp.statusCode == 200) {
            final parsed = jsonDecode(pollResp.body);
            if (parsed is Map && parsed['ready'] == true) {
              payload = parsed.cast<String, dynamic>();
              break;
            }
          }
        } catch (_) {
          // Keep polling while user completes Google Sign-In in browser
        }
        await Future<void>.delayed(const Duration(milliseconds: 1400));
      }

      if (payload == null) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Google Sign-In timed out. Finish signing in inside your browser and try again.',
        );
      }

      final idToken = (payload['idToken'] ?? '').toString().trim();
      final refreshToken = (payload['refreshToken'] ?? '').toString().trim();
      if (idToken.isEmpty) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Google Sign-In did not return a valid Firebase token.',
        );
      }

      final verified = await lookupAccount(idToken, refreshToken: refreshToken);
      final user = verified ??
          FirebaseAuthUser(
            uid: (payload['uid'] ?? '').toString().trim(),
            email: (payload['email'] ?? '').toString().trim(),
            displayName: (payload['displayName'] ?? '').toString().trim(),
            emailVerified: (payload['emailVerified'] as bool?) ?? false,
            idToken: idToken,
            refreshToken: refreshToken,
            expiresAtMs: DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          );

      if (user.uid.isEmpty) {
        return const FirebaseAuthResult(
          ok: false,
          message: 'Firebase account verification failed.',
        );
      }

      await _persist(user);
      return FirebaseAuthResult(
        ok: true,
        user: user,
        message: user.emailVerified
            ? 'Connected as ${user.email.isNotEmpty ? user.email : user.uid}'
            : 'Signed in as ${user.email}, but email is not verified yet.',
      );
    } catch (e) {
      return FirebaseAuthResult(
        ok: false,
        message: 'Google Sign-In error: $e',
      );
    } finally {
      await loopback.close();
    }
  }

  /// Direct Firebase Email & Password Sign-In (requires zero intermediate server).
  static Future<FirebaseAuthResult> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return const FirebaseAuthResult(ok: false, message: 'Enter a valid email address.');
    }
    if (password.length < 6) {
      return const FirebaseAuthResult(ok: false, message: 'Enter a password of at least 6 characters.');
    }

    try {
      final resp = await http
          .post(
            FirebaseAppConfig.signInWithPasswordUri(),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': cleanEmail,
              'password': password,
              'returnSecureToken': true,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final body = jsonDecode(resp.body);
      if (resp.statusCode != 200 || body is! Map) {
        final code = (body is Map && body['error'] is Map)
            ? (body['error']['message'] ?? 'SIGN_IN_FAILED').toString()
            : 'HTTP_${resp.statusCode}';
        return FirebaseAuthResult(ok: false, message: _friendlyAuthError(code));
      }

      final idToken = (body['idToken'] ?? '').toString().trim();
      final refreshToken = (body['refreshToken'] ?? '').toString().trim();
      final expiresIn = int.tryParse((body['expiresIn'] ?? '3600').toString()) ?? 3600;
      final user = await lookupAccount(idToken, refreshToken: refreshToken, expiresInSec: expiresIn);
      if (user == null) {
        return const FirebaseAuthResult(ok: false, message: 'Could not verify Firebase user profile.');
      }

      await _persist(user);
      if (!user.emailVerified) {
        await sendVerificationEmail(idToken);
        return FirebaseAuthResult(
          ok: true,
          user: user,
          message: 'Signed in, but email is not verified yet. A verification link was sent to ${user.email}.',
        );
      }
      return FirebaseAuthResult(
        ok: true,
        user: user,
        message: 'Firebase Cloud connected as ${user.email}',
      );
    } catch (e) {
      return FirebaseAuthResult(ok: false, message: 'Firebase sign-in failed: $e');
    }
  }

  /// Creates a Firebase Email/Password account and sends an email verification link.
  static Future<FirebaseAuthResult> registerWithEmailPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return const FirebaseAuthResult(ok: false, message: 'Enter a valid email address.');
    }
    if (password.length < 6) {
      return const FirebaseAuthResult(ok: false, message: 'Use at least 6 characters for your password.');
    }

    try {
      final resp = await http
          .post(
            FirebaseAppConfig.signUpUri(),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': cleanEmail,
              'password': password,
              'returnSecureToken': true,
            }),
          )
          .timeout(const Duration(seconds: 12));

      final body = jsonDecode(resp.body);
      if (resp.statusCode != 200 || body is! Map) {
        final code = (body is Map && body['error'] is Map)
            ? (body['error']['message'] ?? 'SIGN_UP_FAILED').toString()
            : 'HTTP_${resp.statusCode}';
        return FirebaseAuthResult(ok: false, message: _friendlyAuthError(code));
      }

      final idToken = (body['idToken'] ?? '').toString().trim();
      final refreshToken = (body['refreshToken'] ?? '').toString().trim();
      final expiresIn = int.tryParse((body['expiresIn'] ?? '3600').toString()) ?? 3600;
      await sendVerificationEmail(idToken);
      final user = await lookupAccount(idToken, refreshToken: refreshToken, expiresInSec: expiresIn);
      if (user != null) await _persist(user);
      return FirebaseAuthResult(
        ok: true,
        user: user,
        message: 'Account created. Open the verification email sent to $cleanEmail, then tap Refresh Status.',
      );
    } catch (e) {
      return FirebaseAuthResult(ok: false, message: 'Account creation failed: $e');
    }
  }

  static Future<bool> sendVerificationEmail(String idToken) async {
    if (idToken.trim().isEmpty) return false;
    try {
      final resp = await http
          .post(
            FirebaseAppConfig.sendOobCodeUri(),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'requestType': 'VERIFY_EMAIL',
              'idToken': idToken,
            }),
          )
          .timeout(const Duration(seconds: 8));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static String _friendlyAuthError(String code) {
    switch (code) {
      case 'EMAIL_NOT_FOUND':
      case 'INVALID_LOGIN_CREDENTIALS':
      case 'INVALID_PASSWORD':
        return 'Invalid email or password.';
      case 'EMAIL_EXISTS':
        return 'This email already has a Firebase account. Use Sign In instead.';
      case 'OPERATION_NOT_ALLOWED':
        return 'Email/Password sign-in is disabled in Firebase Console. Use "Sign in with Google" instead.';
      case 'TOO_MANY_ATTEMPTS_TRY_LATER':
        return 'Too many attempts. Please wait a minute and try again.';
      default:
        return 'Firebase Auth error: $code';
    }
  }
}
