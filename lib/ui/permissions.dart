import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'theme.dart';

const String _kAsked = 'permsAskedV2';
const String _kAskedWin = 'permsAskedWinV1';

/// Tests switch the prompt off so it does not cover the screen being tested.
bool skipPermissionPrompt = false;

/// Shows the permission request once, the first time the app opens after sign-in.
/// - On Android / iOS: triggers native runtime permission prompts.
/// - On Windows: guides the user to review Location, Camera, Microphone, Notifications,
///   and Firewall settings with one-click shortcuts to Windows Settings.
Future<void> askPermissionsFirstRun(BuildContext context) async {
  if (kIsWeb || skipPermissionPrompt) return;
  final isMobile = defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final isWin = defaultTargetPlatform == TargetPlatform.windows;
  if (!isMobile && !isWin) return;

  final key = isWin ? _kAskedWin : _kAsked;
  try {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(key) ?? false) return;
    await p.setBool(key, true);
  } catch (_) {
    return;
  }
  if (!context.mounted) return;
  if (isWin) {
    await showWindowsPermissionsDialog(context);
  } else {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PermissionsDialog(),
    );
  }
}

/// Opens the Windows Permissions & Privacy assistant dialog (reopenable anytime from Settings).
Future<void> showWindowsPermissionsDialog(BuildContext context) => showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const _WindowsPermissionsDialog(),
    );

class _WindowsPermissionsDialog extends StatelessWidget {
  const _WindowsPermissionsDialog();

  static const _items = <(IconData, String, String, String)>[
    (
      Icons.my_location,
      'Location',
      'Rooftop solar map centering, local peak sun hours, and office check-in.',
      'ms-settings:privacy-location',
    ),
    (
      Icons.photo_camera_outlined,
      'Camera',
      'Live field check-in photos and rooftop site survey capture.',
      'ms-settings:privacy-webcam',
    ),
    (
      Icons.mic_none_outlined,
      'Microphone (Veera Voice)',
      'Voice queries and spoken assistant conversations with Veera AI.',
      'ms-settings:privacy-microphone',
    ),
    (
      Icons.notifications_outlined,
      'Notifications',
      'Inverter fault alerts, live generation updates, and O&M reminders.',
      'ms-settings:notifications',
    ),
    (
      Icons.shield_outlined,
      'Network & Firewall',
      'Sync inverters, leads, and documents with your office or cloud server.',
      'ms-settings:network-status',
    ),
  ];

  Future<void> _openSettings(String uri) async {
    try {
      await launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: C.chipBlue, shape: BoxShape.circle),
                  child: Icon(Icons.verified_user_outlined, color: C.sky),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Windows Permissions',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                'Enable these Windows privacy switches so Location, Camera, Veera Voice, Notifications, and Sync work smoothly. You can change them anytime in Windows Settings or Solar Planner Pro Settings.',
                style: TextStyle(color: C.mute, fontSize: 13, height: 1.35),
              ),
              const SizedBox(height: 12),
              for (final it in _items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: C.card2,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: C.line),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      Icon(it.$1, color: C.orange, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(it.$2, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                            Text(it.$3, style: TextStyle(color: C.mute, fontSize: 12, height: 1.25)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => _openSettings(it.$4),
                        child: const Text('Open', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ]),
                  ),
                ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                style: FilledButton.styleFrom(
                  backgroundColor: C.orange,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: const Text('Continue to Solar Planner Pro', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
    ('mic', Icons.mic_none_outlined, 'Microphone', 'Talk directly with Veera AI voice assistant.'),
    ('storage', Icons.sd_storage_outlined, 'Storage', 'Save cached photos safely for offline & online sync and download quotations.'),
    ('notification', Icons.notifications_outlined, 'Notifications', 'Inverter and O&M alerts.'),
  ];

  String _label(PermissionStatus s) =>
      s.isGranted || s.isLimited ? 'Allowed' : (s.isPermanentlyDenied ? 'Blocked in Settings' : 'Not allowed');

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
    await ask('mic', Permission.microphone);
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: C.chipBlue, shape: BoxShape.circle),
                  child: Icon(Icons.verified_user_outlined, color: C.sky),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text('Allow access', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                'The app needs these to work properly. You can change them later in phone Settings.',
                style: TextStyle(color: C.mute, fontSize: 13),
              ),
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
                          Text(
                            result[it.$1]!,
                            style: TextStyle(
                              color: result[it.$1] == 'Allowed' ? C.green : C.amber,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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
                child: Text(
                  done ? 'Continue' : (busy ? 'Asking...' : 'Allow access'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (!done)
                TextButton(
                  onPressed: busy ? null : () => Navigator.pop(context),
                  child: const Text('Not now'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
