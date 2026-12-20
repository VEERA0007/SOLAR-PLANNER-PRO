import 'dart:convert';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform, kIsWeb;
import 'package:http/http.dart' as http;
import 'accounts.dart';
import 'backend_service.dart';
import 'emp_data.dart';
import 'firebase_auth_service.dart';
import 'firebase_config.dart';
import 'firebase_service.dart';
import 'fleet.dart';
import 'media_cache.dart';
import 'service_data.dart';

class OrgSyncResult {
  final bool serverSynced;
  final bool firebaseConnected;
  final bool firebaseCloudSynced;
  final int firebasePushed;
  final int firebasePulled;
  final FirebaseAuthUser? refreshedFirebaseUser;
  final String serverUrl;
  final String summary;
  final int cachedImages;
  final int pendingImages;

  const OrgSyncResult({
    required this.serverSynced,
    required this.firebaseConnected,
    this.firebaseCloudSynced = false,
    this.firebasePushed = 0,
    this.firebasePulled = 0,
    this.refreshedFirebaseUser,
    required this.serverUrl,
    required this.summary,
    required this.cachedImages,
    required this.pendingImages,
  });
}

/// Automatic organization-wide background sync for SOLAR PLANNER PRO.
/// Employees across branches never need to manually type a server URL:
/// 1. Uses configured backend URL if Admin set one.
/// 2. Falls back to compile-time `--dart-define=SOLAR_API_BASE_URL=...` baked into the build.
/// 3. On Windows / macOS / Linux desktop, automatically connects to `http://localhost:3001`
///    (the SOLAR PLANNER PRO standalone server).
/// 4. When signed in with a verified Google / Firebase Cloud account, directly reads & writes
///    the exact same Enterprise Firestore collections as SOLAR PLANNER.
class OrgSyncService {
  static String _cachedReachableUrl = '';
  static DateTime _lastProbeAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Synchronous best server URL — never asks the user to type a URL manually.
  static String resolveEffectiveServerUrl(String configuredUrl) {
    if (configuredUrl.trim().isNotEmpty) {
      return BackendService.cleanBaseUrl(configuredUrl);
    }
    if (_cachedReachableUrl.isNotEmpty) return _cachedReachableUrl;
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      return 'http://localhost:3001';
    }
    return BackendService.cleanBaseUrl(BackendService.kDefaultBackendUrl);
  }

  static Future<bool> _probeServer(String baseUrl, {int timeoutMs = 2000}) async {
    if (baseUrl.isEmpty) return false;
    try {
      final req = http.Request('GET', Uri.parse('$baseUrl/api/local-directory/status'))
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      final streamed = await req.send().timeout(Duration(milliseconds: timeoutMs));
      // Reject HTTP 302 / HTML cookie-check redirects from private preview links!
      if (streamed.statusCode != 200) return false;
      final ctype = (streamed.headers['content-type'] ?? '').toLowerCase();
      if (!ctype.contains('application/json')) return false;
      final body = await streamed.stream.bytesToString().timeout(Duration(milliseconds: timeoutMs));
      return body.contains('"ok"') || body.contains('"status"');
    } catch (_) {
      return false;
    }
  }

  /// Automatically connects in the background:
  /// 1) Explicit custom server URL if Admin configured one
  /// 2) Local silent background PC server (http://localhost:3001) on Desktop if running
  /// 3) Built-in cloud database/server URL automatically on Android, iOS, Windows & Web
  /// 4) Returns '' silently when completely offline so the app continues seamlessly in offline mode
  static Future<String> resolveReachableServerUrl(
    String configuredUrl, {
    bool forceProbe = false,
  }) async {
    if (!forceProbe &&
        _cachedReachableUrl.isNotEmpty &&
        DateTime.now().difference(_lastProbeAt).inSeconds < 45) {
      return _cachedReachableUrl;
    }
    final candidates = <String>[];
    if (configuredUrl.trim().isNotEmpty) {
      candidates.add(BackendService.cleanBaseUrl(configuredUrl));
    }
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      candidates.add('http://localhost:3001');
    }
    final primaryCloud = BackendService.cleanBaseUrl(BackendService.kDefaultBackendUrl);
    if (primaryCloud.isNotEmpty && !candidates.contains(primaryCloud)) {
      candidates.add(primaryCloud);
    }
    final fallbackCloud = BackendService.cleanBaseUrl(BackendService.kFallbackBackendUrl);
    if (fallbackCloud.isNotEmpty && !candidates.contains(fallbackCloud)) {
      candidates.add(fallbackCloud);
    }

    for (final url in candidates) {
      final isLocal = url.startsWith('http://localhost');
      final ok = await _probeServer(url, timeoutMs: isLocal ? 1200 : 3000);
      if (ok) {
        _cachedReachableUrl = url;
        _lastProbeAt = DateTime.now();
        return url;
      }
    }
    _lastProbeAt = DateTime.now();
    return '';
  }

  static Future<OrgSyncResult> syncOrganizationData({
    required String configuredBackendUrl,
    required UserRole? role,
    required String loginMobile,
    String ticketHash = '',
    String centralSessionToken = '',
    required String actorName,
    String actorDesignation = 'Solar Consultant',
    String actorEmail = '',
    FirebaseAuthUser? firebaseUser,
    required EmpData emp,
    required List<UscHistoryItem> uscHistory,
    required List<FleetPlant> fleet,
    required List<ServiceEntry> services,
    required Map<String, dynamic> profileJson,
    void Function(ServiceEntry entry)? onRemoteService,
    void Function(UscHistoryItem item)? onRemoteUsc,
  }) async {
    final serverUrl = await resolveReachableServerUrl(configuredBackendUrl);
    var serverSynced = false;
    var serverNote = '';

    // 1. Push organization operational records to PRO server automatically
    if (serverUrl.isNotEmpty && role != null && loginMobile.isNotEmpty) {
      try {
        final collections = <String, dynamic>{
          'attendance': emp.attendance.map((e) => e.toJson()).toList(),
          'leaves': emp.leaves.map((e) => e.toJson()).toList(),
          'tourBills': emp.tours.map((e) => e.toJson()).toList(),
          'leads': emp.leads.map((e) => e.toJson()).toList(),
          'quotations': emp.quotes.map((e) => e.toJson()).toList(),
          'maintenance': services.map((e) => e.toJson()).toList(),
          'uscHistory': uscHistory.map((e) => e.toJson()).toList(),
          'inverterPlants': fleet.map((e) => e.toJson()).toList(),
          'profiles': [
            {
              ...profileJson,
              'id': loginMobile,
              'mobile': loginMobile,
              'role': role.name,
              'name': actorName,
            }
          ],
        };

        final resp = await http
            .post(
              Uri.parse('$serverUrl/api/org-sync/push'),
              headers: {
                'Content-Type': 'application/json',
                'X-App-Id': 'planner-pro',
                if (centralSessionToken.isNotEmpty) 'Authorization': 'Bearer $centralSessionToken',
                'X-Sync-Role': role.name,
                if (ticketHash.isNotEmpty) 'X-Sync-Ticket': ticketHash,
              },
              body: jsonEncode({
                'actorMobile': loginMobile,
                'actorRole': role.name,
                'actorName': actorName,
                'role': role.name,
                if (ticketHash.isNotEmpty) 'ticketHash': ticketHash,
                'appName': FirebaseAppConfig.appName,
                'deviceId': kIsWeb ? 'flutter_web' : defaultTargetPlatform.name,
                'collections': collections,
              }),
            )
            .timeout(const Duration(seconds: 9));

        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final parsed = jsonDecode(resp.body);
          if (parsed is Map && parsed['ok'] == true) {
            serverSynced = true;
            serverNote = 'Server synced (${parsed['mergedCount'] ?? 0} records)';
          }
        }
      } catch (_) {
        serverNote = 'Offline cache active (server will sync automatically when reachable)';
      }
    }

    // 2. Flush any offline cached images to server media-cache folder
    final media = await MediaCacheService.flushPendingUploads(
      serverBaseUrl: serverUrl,
      authRole: role?.name ?? '',
      ticketHash: ticketHash,
      centralSessionToken: centralSessionToken,
    );

    // 3. Direct authenticated Firebase Firestore sync (same database & collections as SOLAR PLANNER)
    FirebaseAuthUser? activeFbUser = firebaseUser;
    var firebaseCloudSynced = false;
    var firebasePushed = 0;
    var firebasePulled = 0;
    var firebaseNote = '';

    if (activeFbUser != null) {
      activeFbUser = await FirebaseAuthService.ensureFreshSession(activeFbUser);
    }

    final fbHealth = await FirebaseService.testConnection(idToken: activeFbUser?.idToken);

    if (activeFbUser != null && activeFbUser.canWriteFirestore) {
      final cloudRes = await FirebaseService.syncAllOperations(
        user: activeFbUser,
        emp: emp,
        services: services,
        uscHistory: uscHistory,
        actorName: actorName.isNotEmpty ? actorName : activeFbUser.displayName,
        actorDesignation: actorDesignation,
        actorMobile: loginMobile,
        actorEmail: actorEmail.isNotEmpty ? actorEmail : activeFbUser.email,
        onRemoteService: onRemoteService,
        onRemoteUsc: onRemoteUsc,
      );
      firebaseCloudSynced = cloudRes.ok;
      firebasePushed = cloudRes.pushedCount;
      firebasePulled = cloudRes.pulledCount;
      firebaseNote = cloudRes.summary;
    } else if (fbHealth.ok) {
      firebaseNote = activeFbUser != null
          ? 'Firebase connected (verify email for direct writes)'
          : 'Firebase live (sign in with Google for direct Firestore sync)';
    } else {
      firebaseNote = 'Offline mode';
    }

    final parts = <String>[];
    if (serverSynced) {
      parts.add(serverNote);
    } else if (serverUrl.isNotEmpty) {
      parts.add('Local cache queued');
    }
    if (firebaseNote.isNotEmpty) parts.add(firebaseNote);
    if (media.total > 0) {
      parts.add('${media.total} cached images (${media.pending} pending)');
    }

    return OrgSyncResult(
      serverSynced: serverSynced,
      firebaseConnected: fbHealth.ok || firebaseCloudSynced,
      firebaseCloudSynced: firebaseCloudSynced,
      firebasePushed: firebasePushed,
      firebasePulled: firebasePulled,
      refreshedFirebaseUser: activeFbUser,
      serverUrl: serverUrl,
      summary: parts.join(' · '),
      cachedImages: media.total,
      pendingImages: media.pending,
    );
  }
}
