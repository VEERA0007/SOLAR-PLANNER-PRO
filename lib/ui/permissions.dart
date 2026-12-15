import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'theme.dart';

const String _kAsked = 'permsAskedV2';

/// Tests switch the prompt off so it does not cover the screen being tested.
bool skipPermissionPrompt = false;

/// Shows the permission request once, the first time the app opens after sign-in.
/// (Android asks for permissions while the app runs, not at install time, so this is the
/// earliest point where the system prompts can appear.)
Future<void> askPermissionsFirstRun(BuildContext context) async {
  if (kIsWeb ||
      skipPermissionPrompt ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) return;
  try {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_kAsked) ?? false) return;
    await p.setBool(_kAsked, true);
  } catch (_) {
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const PermissionsDialog());
}

class PermissionsDialog extends StatefulWidget {
  const PermissionsDialog({super.key});
  @override
  State<PermissionsDialog> createState() => _PermissionsDialogState();
}

class _PermissionsDialogState extends State<PermissionsDialog> {
  final Map<String, String> result = {};
  bool busy = false;
  bool done = false;

  static const items = <(String id, IconData icon, String title, String why)>[
    ('location', Icons.my_location, 'Location', 'Office check-in, live position on the rooftop map, local sun and tariff.'),
    ('camera', Icons.photo_camera_outlined, 'Camera', 'Live face photo when you check in away from the office.'),
    ('storage', Icons.sd_storage_outlined, 'Storage', 'Save cached photos safely for offline & online sync and download quotations.'),
    ('notification', Icons.notifications_outlined, 'Notifications', 'Inverter and O&M alerts.'),
  ];

  String _label(PermissionStatus s) => s.isGranted || s.isLimited ? 'Allowed' : (s.isPermanentlyDenied ? 'Blocked in Settings' : 'Not allowed');

  Future<void> _allow() async {
    setState(() => busy = true);
    Future<void> ask(String id, Permission perm) async {
      try {
        final s = await perm.request();
        result[id] = _label(s);
      } catch (_) {
        result[id] = 'Not available';
      }
      if (mounted) setState(() {});
    }

    await ask('location', Permission.locationWhenInUse);
    await ask('camera', Permission.camera);
    // Request Media Images (Android 13+ READ_MEDIA_IMAGES) and legacy Storage (Android <= 12)
    try {
      PermissionStatus s = await Permission.photos.request();
      if (!s.isGranted && !s.isLimited) {
        final legacy = await Permission.storage.request();
        if (legacy.isGranted || legacy.isLimited) s = legacy;
      }
      result['storage'] = s.isGranted || s.isLimited ? 'Allowed' : 'App cache storage ready';
    } catch (_) {
      result['storage'] = 'App cache storage ready';
    }
    await ask('notification', Permission.notification);
    if (mounted) {
      setState(() {
        busy = false;
        done = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: C.chipBlue, shape: BoxShape.circle),
                child: Icon(Icons.verified_user_outlined, color: C.sky),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Text('Allow access', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 8),
            Text('The app needs these to work properly. You can change them later in phone Settings.', style: TextStyle(color: C.mute, fontSize: 13)),
            const SizedBox(height: 12),
            for (final it in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(it.$2, color: C.orange, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(it.$3, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                      Text(it.$4, style: TextStyle(color: C.mute, fontSize: 12.5, height: 1.3)),
                      if (result[it.$1] != null)
                        Text(result[it.$1]!, style: TextStyle(color: result[it.$1] == 'Allowed' ? C.green : C.amber, fontSize: 12, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ]),
              ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: busy ? null : (done ? () => Navigator.pop(context) : _allow),
              style: FilledButton.styleFrom(
                backgroundColor: C.orange,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              ),
              child: Text(done ? 'Continue' : (busy ? 'Asking...' : 'Allow access'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            if (!done)
              TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Not now')),
          ]),
        ),
      ),
    );
  }
}
