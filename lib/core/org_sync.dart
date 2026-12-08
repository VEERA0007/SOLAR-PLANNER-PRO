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
  static String resolveEffectiveServerUrl(String configuredUrl) {
    final explicit = BackendService.cleanBaseUrl(configuredUrl);
    if (explicit.isNotEmpty) return explicit;
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      return 'http://localhost:3001';
    }
    return '';
  }

  static Future<OrgSyncResult> syncOrganizationData({
    required String configuredBackendUrl,
    required UserRole? role,
    required String loginMobile,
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
    final serverUrl = resolveEffectiveServerUrl(configuredBackendUrl);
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
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'actorMobile': loginMobile,
                'actorRole': role.name,
                'actorName': actorName,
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
    final media = await MediaCacheService.flushPendingUploads(serverBaseUrl: serverUrl);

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
