import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'update_cancel.dart';
import 'update_web.dart' if (dart.library.io) 'update_io.dart' as plat;

export 'update_cancel.dart';

/// GitHub repository whose Releases hold new builds. Must be public for the check to work.
const String kUpdateRepo = String.fromEnvironment('SOLAR_UPDATE_REPO', defaultValue: 'VEERA0007/SOLAR-PLANNER-PRO');

class UpdateInfo {
  final int build;
  final String versionName;
  final String? downloadUrl; // direct file for this platform, if any
  final String pageUrl;
  final int size; // bytes of the download, 0 when unknown
  const UpdateInfo(this.build, this.versionName, this.downloadUrl, this.pageUrl, {this.size = 0});

  /// "v1.0.2 · 152" for the update card.
  String get label {
    final v = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(versionName)?.group(1);
    return v == null ? 'build $build' : 'v$v · $build';
  }
}

class UpdateResult {
  final UpdateInfo? update; // non-null when a newer build exists
  final String message;
  final String currentVersion;
  final String currentLabel;
  const UpdateResult(this.update, this.message, this.currentVersion, {this.currentLabel = ''});
}

List<int>? _parseSemver(String raw) {
  final m = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(raw);
  if (m == null) return null;
  return [int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)];
}

int _compareSemver(String a, String b) {
  final pa = _parseSemver(a);
  final pb = _parseSemver(b);
  if (pa == null || pb == null) return 0;
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i] > pb[i] ? 1 : -1;
  }
  return 0;
}

({int build, String ver, String name, String page, List assets}) _extractRelease(Map<String, dynamic> j) {
  final tag = (j['tag_name'] as String?) ?? '';
  final name = (j['name'] as String?) ?? tag;
  final body = (j['body'] as String?) ?? '';
  final explicitBuild = (j['buildNumber'] as num?)?.toInt() ?? 0;
  final buildFromTag = RegExp(r'build[-_]?(\d+)$', caseSensitive: false).firstMatch(tag)?.group(1);
  final buildFromMeta = RegExp(r'build\s*#?(\d+)', caseSensitive: false).firstMatch('$name $body')?.group(1);
  final build = explicitBuild > 0
      ? explicitBuild
      : (int.tryParse(buildFromTag ?? buildFromMeta ?? '') ?? 0);
  final ver = RegExp(r'(\d+\.\d+\.\d+)').firstMatch('$tag $name')?.group(1) ?? '';
  final page = (j['html_url'] as String?) ?? 'https://github.com/$kUpdateRepo/releases';
  final assets = (j['assets'] as List?) ?? const [];
  return (build: build, ver: ver, name: name.isNotEmpty ? name : tag, page: page, assets: assets);
}

bool _isNewer(int latestBuild, int myBuild, String latestVer, String myVer) {
  if (latestBuild > myBuild) return true;
  if (latestVer.isNotEmpty && myVer.isNotEmpty && _compareSemver(latestVer, myVer) > 0) return true;
  return false;
}

Future<UpdateResult> checkForUpdate({String? serverBaseUrl, bool forceFresh = false}) async {
  String current = '', label = '';
  try {
    final info = await PackageInfo.fromPlatform();
    current = '${info.version} (build ${info.buildNumber})';
    label = 'v${info.version} · ${info.buildNumber}';
    final myBuild = int.tryParse(info.buildNumber) ?? 0;
    final myVer = info.version;

    Map<String, dynamic>? j;
    final cleanServer = (serverBaseUrl ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanServer.isNotEmpty) {
      try {
        final forceQs = forceFresh ? '&force=1' : '';
        final sr = await http
            .get(Uri.parse('$cleanServer/api/app/latest-release?repo=${Uri.encodeQueryComponent(kUpdateRepo)}$forceQs&_=${DateTime.now().millisecondsSinceEpoch}'))
            .timeout(const Duration(seconds: 6));
        if (sr.statusCode == 200) {
          final parsed = jsonDecode(sr.body) as Map<String, dynamic>;
          if (parsed['ok'] == true) {
            j = {
              'tag_name': parsed['tagName'] ?? '',
              'name': parsed['name'] ?? parsed['tagName'] ?? '',
              'body': parsed['body'] ?? '',
              'html_url': parsed['releasePageUrl'] ?? 'https://github.com/$kUpdateRepo/releases',
              'buildNumber': parsed['buildNumber'] ?? 0,
              'assets': parsed['assets'] ?? const [],
            };
          }
        }
      } catch (_) {}
    }

    // If server returned no update (could be cached or stale), verify live against GitHub Releases directly
    final needsLiveGithub = j == null ||
        () {
          final r = _extractRelease(j!);
          return !_isNewer(r.build, myBuild, r.ver, myVer);
        }();

    if (needsLiveGithub) {
      try {
        final r = await http
            .get(
              Uri.parse('https://api.github.com/repos/$kUpdateRepo/releases/latest?_=${DateTime.now().millisecondsSinceEpoch}'),
              headers: {'Accept': 'application/vnd.github+json', 'Cache-Control': 'no-cache'},
            )
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) {
          j = jsonDecode(r.body) as Map<String, dynamic>;
        } else if (j == null) {
          if (r.statusCode == 404 || r.statusCode == 403) {
            return UpdateResult(null, 'Update check unavailable (the release page is private).', current, currentLabel: label);
          }
          return UpdateResult(null, 'Update check failed (${r.statusCode}).', current, currentLabel: label);
        }
      } catch (_) {
        if (j == null) rethrow;
      }
    }

    if (j == null) {
      return UpdateResult(null, 'Could not check for updates (offline?).', current, currentLabel: label);
    }

    final rel = _extractRelease(j);
    if (!_isNewer(rel.build, myBuild, rel.ver, myVer)) {
      return UpdateResult(null, 'You are on the latest version.', current, currentLabel: label);
    }

    String? url;
    var size = 0;
    final want = _assetMatcher();
    if (want != null) {
      // On Windows, prefer the proper Setup Installer (.exe) over the portable (.zip) fallback.
      for (final a in rel.assets) {
        final n = ((a as Map)['name'] as String?) ?? '';
        final low = n.toLowerCase();
        if (!want(low)) continue;
        final isPreferredExe = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows && low.endsWith('.exe');
        if (url == null || isPreferredExe) {
          url = a['browser_download_url'] as String?;
          size = (a['size'] as num?)?.toInt() ?? 0;
          if (isPreferredExe) break;
        }
      }
    }
    return UpdateResult(
      UpdateInfo(rel.build, rel.name, url, rel.page, size: size),
      'Update available: ${rel.name}',
      current,
      currentLabel: label,
    );
  } catch (_) {
    return UpdateResult(null, 'Could not check for updates (offline?).', current, currentLabel: label);
  }
}

bool Function(String)? _assetMatcher() {
  if (kIsWeb) return null;
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return (n) => n.endsWith('.apk') && !n.contains('arm64');
    case TargetPlatform.windows:
      return (n) => n.contains('windows') && (n.endsWith('.zip') || n.endsWith('.exe'));
    case TargetPlatform.macOS:
      return (n) => n.contains('macos') && (n.endsWith('.dmg') || n.endsWith('.zip'));
    case TargetPlatform.linux:
      return (n) => n.contains('linux') && (n.endsWith('.tar.gz') || n.endsWith('.appimage') || n.endsWith('.zip'));
    case TargetPlatform.iOS:
      return (n) => n.endsWith('.ipa');
    default:
      return null;
  }
}

/// True when this platform can download and install the update itself.
bool get canDownloadUpdate => plat.platformCanDownload;

Future<String?> downloadUpdate(String url, int sizeHint, void Function(int got, int total) onProgress, UpdateCancel cancel) =>
    plat.platformDownload(url, sizeHint, onProgress, cancel);

Future<String> installUpdate(String path) => plat.platformInstall(path);
