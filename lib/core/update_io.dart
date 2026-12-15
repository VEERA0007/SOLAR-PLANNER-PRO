import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'update_cancel.dart';

/// All native platforms (Android, Windows, macOS, Linux, iOS) can download updates inside the app.
bool get platformCanDownload =>
    Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isLinux || Platform.isIOS;

/// Downloads [url] to a temporary file, reporting (received, total) bytes.
/// Returns the file path, or null when the user cancelled.
Future<String?> platformDownload(
  String url,
  int sizeHint,
  void Function(int got, int total) onProgress,
  UpdateCancel cancel,
) async {
  final dir = await getTemporaryDirectory();
  final fileName = Uri.parse(url).pathSegments.isNotEmpty ? Uri.parse(url).pathSegments.last : 'solar_planner_pro_update';
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  final client = http.Client();
  cancel.client = client;
  IOSink? sink;
  try {
    final req = http.Request('GET', Uri.parse(url));
    req.headers['User-Agent'] = 'SolarPlannerPro-Updater/1.0';
    final resp = await client.send(req);
    if (resp.statusCode != 200) throw 'The server answered ${resp.statusCode}';
    final total = (resp.contentLength ?? 0) > 0 ? resp.contentLength! : sizeHint;
    sink = file.openWrite();
    var got = 0;
    await for (final chunk in resp.stream) {
      if (cancel.cancelled) break;
      sink.add(chunk);
      got += chunk.length;
      onProgress(got, total);
    }
    await sink.close();
    sink = null;
    if (cancel.cancelled) {
      try {
        file.deleteSync();
      } catch (_) {}
      return null;
    }
    return file.path;
  } catch (e) {
    try {
      await sink?.close();
    } catch (_) {}
    try {
      file.deleteSync();
    } catch (_) {}
    if (cancel.cancelled) return null;
    rethrow;
  } finally {
    client.close();
  }
}

/// Hands the downloaded update to the OS installer or updater across Android, Windows, macOS, Linux, and iOS.
Future<String> platformInstall(String path) async {
  if (Platform.isAndroid) {
    final r = await OpenFilex.open(path, type: 'application/vnd.android.package-archive');
    return r.type == ResultType.done
        ? 'The installer is open. Tap Install to finish updating.'
        : 'Could not open the installer: ${r.message}';
  }
  if (Platform.isWindows) {
    final exe = Platform.resolvedExecutable;
    final exeName = exe.split(Platform.pathSeparator).last;
    final appDir = File(exe).parent.path;
    final tmp = Directory.systemTemp.path;
    final stage = '$tmp\\SolarPlannerProUpdate';
    final bat = File('$tmp\\solar_planner_pro_update.bat');
    final lines = [
      '@echo off',
      'timeout /t 2 /nobreak >nul',
      'taskkill /F /IM "$exeName" >nul 2>&1',
      'timeout /t 1 /nobreak >nul',
      'rmdir /s /q "$stage" 2>nul',
      'powershell -NoProfile -Command "Expand-Archive -Force -LiteralPath \'$path\' -DestinationPath \'$stage\'"',
      'robocopy "$stage" "$appDir" /E /IS /IT /R:5 /W:1 >nul',
      'start "" "$exe"',
    ];
    bat.writeAsStringSync('${lines.join('\r\n')}\r\n');
    await Process.start('cmd', ['/c', bat.path], mode: ProcessStartMode.detached);
    exit(0);
  }
  if (Platform.isMacOS) {
    try {
      await Process.run('open', [path]);
      return path.toLowerCase().endsWith('.dmg')
          ? 'Disk image opened. Drag Solar Planner Pro to Applications to complete the update.'
          : 'Update archive opened. Move Solar Planner Pro.app into Applications.';
    } catch (_) {
      final r = await OpenFilex.open(path);
      return r.type == ResultType.done ? 'Update package opened.' : 'Saved at $path';
    }
  }
  if (Platform.isLinux) {
    try {
      if (path.toLowerCase().endsWith('.appimage')) {
        await Process.run('chmod', ['+x', path]);
        await Process.start(path, const [], mode: ProcessStartMode.detached);
        return 'Launched updated Solar Planner Pro AppImage.';
      }
      final parentDir = File(path).parent.path;
      await Process.start('xdg-open', [parentDir], mode: ProcessStartMode.detached);
      return 'Downloaded update archive to $path. Extract and run ./run.sh to update.';
    } catch (_) {
      return 'Saved update archive at $path';
    }
  }
  final r = await OpenFilex.open(path);
  return r.type == ResultType.done ? 'Opened. Install the .ipa with your sideloading tool.' : 'Saved at $path';
}
