import 'dart:convert';
import 'dart:io' show Directory, File;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_config.dart';

/// Offline-first + Online-synced persistent image cache for SOLAR PLANNER PRO.
/// Stores captured images safely as cache files on device storage (and data URIs on Web)
/// so they are always available offline, and automatically uploads pending images to
/// the organization server `/api/media/cache` whenever online.
class MediaCacheItem {
  final String id;
  final String category;
  final String localPath;
  final String ownerMobile;
  final String createdAtIso;
  bool synced;
  String serverUrl;

  MediaCacheItem({
    required this.id,
    required this.category,
    required this.localPath,
    required this.ownerMobile,
    required this.createdAtIso,
    this.synced = false,
    this.serverUrl = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category,
        'localPath': localPath,
        'ownerMobile': ownerMobile,
        'createdAtIso': createdAtIso,
        'synced': synced,
        'serverUrl': serverUrl,
      };

  factory MediaCacheItem.fromJson(Map<String, dynamic> j) => MediaCacheItem(
        id: (j['id'] ?? '').toString(),
        category: (j['category'] ?? 'general').toString(),
        localPath: (j['localPath'] ?? '').toString(),
        ownerMobile: (j['ownerMobile'] ?? '').toString(),
        createdAtIso: (j['createdAtIso'] ?? '').toString(),
        synced: j['synced'] == true,
        serverUrl: (j['serverUrl'] ?? '').toString(),
      );
}

class MediaCacheService {
  static const String _kIndexKey = 'solar_pro_media_cache_index_v1';

  static Future<List<MediaCacheItem>> loadIndex() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kIndexKey);
      if (raw == null || raw.isEmpty) return [];
      final parsed = jsonDecode(raw);
      if (parsed is! List) return [];
      return parsed
          .whereType<Map>()
          .map((e) => MediaCacheItem.fromJson(e.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveIndex(List<MediaCacheItem> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final capped = items.length > 300 ? items.sublist(0, 300) : items;
      await prefs.setString(_kIndexKey, jsonEncode(capped.map((e) => e.toJson()).toList()));
    } catch (_) {
      // ignore storage errors
    }
  }

  static String _safeSeg(String raw, String fallback) {
    final s = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return s.isEmpty ? fallback : (s.length > 48 ? s.substring(0, 48) : s);
  }

  static String? _detectSafeImageMime(List<int> bytes) {
    if (bytes.length < 12 || bytes.length > 6 * 1024 * 1024) return null;
    // Block PE/EXE (MZ), ELF, Mach-O, and shell scripts
    if (bytes[0] == 0x4D && bytes[1] == 0x5A) return null;
    if (bytes[0] == 0x7F && bytes[1] == 0x45 && bytes[2] == 0x4C && bytes[3] == 0x46) return null;
    if (bytes[0] == 0x23 && bytes[1] == 0x21) return null;
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return 'image/png';
    if (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
        bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50) {
      return 'image/webp';
    }
    return null;
  }

  /// Persists a captured image into the app's offline cache storage directory (or
  /// base64 data URI on Web), registers it in the cache queue, and immediately
  /// attempts background upload to `/api/media/cache` if a server URL is available.
  static Future<String> cacheCapturedImage({
    required XFile file,
    required String id,
    required String category,
    String ownerMobile = '',
    String serverBaseUrl = '',
    String authRole = '',
    String ticketHash = '',
  }) async {
    final safeCat = _safeSeg(category, 'general');
    final safeId = _safeSeg(id, 'img_${DateTime.now().millisecondsSinceEpoch}');
    final bytes = await file.readAsBytes();
    final mime = _detectSafeImageMime(bytes);
    if (mime == null) {
      throw const FormatException('Only verified JPEG, PNG, or WebP images up to 6 MB are allowed.');
    }
    final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';

    String localPath;
    if (kIsWeb) {
      localPath = dataUrl;
    } else {
      final base = await getApplicationDocumentsDirectory();
      final cacheDir = Directory('${base.path}/solar_planner_pro_cache/$safeCat');
      if (!cacheDir.existsSync()) {
        cacheDir.createSync(recursive: true);
      }
      localPath = '${cacheDir.path}/$safeId.jpg';
      await File(localPath).writeAsBytes(bytes, flush: true);
    }

    final item = MediaCacheItem(
      id: safeId,
      category: safeCat,
      localPath: localPath,
      ownerMobile: ownerMobile.replaceAll(RegExp(r'\D'), ''),
      createdAtIso: DateTime.now().toUtc().toIso8601String(),
      synced: false,
    );

    final index = await loadIndex();
    index.removeWhere((x) => x.id == item.id && x.category == item.category);
    index.insert(0, item);
    await _saveIndex(index);

    if (serverBaseUrl.trim().isNotEmpty) {
      // Fire-and-forget immediate upload so UI never blocks offline
      _uploadSingle(item, dataUrl, serverBaseUrl, authRole: authRole, ticketHash: ticketHash).then((url) async {
        if (url != null && url.isNotEmpty) {
          final current = await loadIndex();
          for (final rec in current) {
            if (rec.id == item.id && rec.category == item.category) {
              rec.synced = true;
              rec.serverUrl = url;
            }
          }
          await _saveIndex(current);
        }
      }).catchError((_) {});
    }

    return localPath;
  }

  static Future<String?> _uploadSingle(
    MediaCacheItem item,
    String dataUrl,
    String serverBaseUrl, {
    String authRole = '',
    String ticketHash = '',
    String centralSessionToken = '',
  }) async {
    final base = serverBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return null;
    try {
      final resp = await http
          .post(
            Uri.parse('$base/api/media/cache'),
            headers: {
              'Content-Type': 'application/json',
              'X-App-Id': 'planner-pro',
              if (centralSessionToken.isNotEmpty) 'Authorization': 'Bearer $centralSessionToken',
              if (authRole.isNotEmpty) 'X-Sync-Role': authRole,
              if (ticketHash.isNotEmpty) 'X-Sync-Ticket': ticketHash,
            },
            body: jsonEncode({
              'id': item.id,
              'category': item.category,
              'dataUrl': dataUrl,
              'ownerMobile': item.ownerMobile,
              'appName': FirebaseAppConfig.appName,
              if (authRole.isNotEmpty) 'role': authRole,
              if (ticketHash.isNotEmpty) 'ticketHash': ticketHash,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map && decoded['ok'] == true) {
          return (decoded['url'] ?? '').toString();
        }
      }
    } catch (_) {
      // Remains safely queued offline for next retry
    }
    return null;
  }

  /// Uploads all locally cached images that have not yet been mirrored to the server.
  static Future<({int total, int pending, int uploadedNow})> flushPendingUploads({
    required String serverBaseUrl,
    String authRole = '',
    String ticketHash = '',
    String centralSessionToken = '',
  }) async {
    final index = await loadIndex();
    if (index.isEmpty) return (total: 0, pending: 0, uploadedNow: 0);
    final base = serverBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      final p = index.where((x) => !x.synced).length;
      return (total: index.length, pending: p, uploadedNow: 0);
    }

    var uploadedNow = 0;
    var dirty = false;
    for (final item in index) {
      if (item.synced) continue;
      String? dataUrl;
      if (item.localPath.startsWith('data:')) {
        dataUrl = item.localPath;
      } else if (!kIsWeb && item.localPath.isNotEmpty) {
        try {
          final f = File(item.localPath);
          if (f.existsSync()) {
            final bytes = await f.readAsBytes();
            dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
          }
        } catch (_) {}
      }
      if (dataUrl == null || dataUrl.isEmpty) continue;
      final url = await _uploadSingle(item, dataUrl, base, authRole: authRole, ticketHash: ticketHash);
      if (url != null && url.isNotEmpty) {
        item.synced = true;
        item.serverUrl = url;
        uploadedNow++;
        dirty = true;
      }
    }
    if (dirty) {
      await _saveIndex(index);
    }
    final remaining = index.where((x) => !x.synced).length;
    return (total: index.length, pending: remaining, uploadedNow: uploadedNow);
  }

  static Future<({int total, int pending})> counts() async {
    final index = await loadIndex();
    return (total: index.length, pending: index.where((x) => !x.synced).length);
  }
}
