import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Local loopback HTTP callback listener (127.0.0.1:<ephemeralPort>/firebase-callback)
/// used on Windows, macOS, Linux, Android, and iOS for instant Google Sign-In return.
class LoopbackAuthReceiver {
  HttpServer? _server;
  final Completer<Map<String, dynamic>?> _completer = Completer<Map<String, dynamic>?>();

  Future<String> start(String expectedSessionId) async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      unawaited(_listen(server, expectedSessionId));
      return 'http://127.0.0.1:${server.port}/firebase-callback';
    } catch (_) {
      return '';
    }
  }

  Future<void> _listen(HttpServer server, String expectedSessionId) async {
    try {
      await for (final req in server) {
        req.response.headers.set('Access-Control-Allow-Origin', '*');
        req.response.headers.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
        req.response.headers.set('Access-Control-Allow-Headers', 'Content-Type');

        if (req.method == 'OPTIONS') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          continue;
        }

        if (req.method == 'POST' && req.uri.path == '/firebase-callback') {
          try {
            final raw = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              final map = decoded.cast<String, dynamic>();
              final sid = (map['sessionId'] ?? '').toString().trim();
              if (sid == expectedSessionId && !_completer.isCompleted) {
                req.response.statusCode = HttpStatus.ok;
                req.response.headers.contentType = ContentType.json;
                req.response.write('{"ok":true}');
                await req.response.close();
                _completer.complete(map);
                await close();
                return;
              }
            }
          } catch (_) {}
        }

        req.response.statusCode = HttpStatus.badRequest;
        req.response.write('{"ok":false}');
        await req.response.close();
      }
    } catch (_) {
      if (!_completer.isCompleted) _completer.complete(null);
    }
  }

  Future<Map<String, dynamic>?> get result => _completer.future;

  Future<void> close() async {
    final s = _server;
    _server = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
    }
    if (!_completer.isCompleted) {
      _completer.complete(null);
    }
  }
}
