import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// A picture saved by the app: a file path on the phone, or a data: URL on the web.
ImageProvider? photoImage(String v) {
  if (v.isEmpty) return null;
  try {
    if (v.startsWith('data:')) {
      final i = v.indexOf(',');
      if (i < 0) return null;
      return MemoryImage(base64Decode(v.substring(i + 1)));
    }
    if (kIsWeb) return null;
    final f = File(v);
    if (!f.existsSync()) return null;
    return FileImage(f);
  } catch (_) {
    return null;
  }
}
