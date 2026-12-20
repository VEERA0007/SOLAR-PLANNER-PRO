import 'package:flutter/material.dart';

import '../core/firebase_auth_service.dart';
import '../core/firebase_config.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens the Firebase Cloud Sign-In dialog (Google Sign-In + direct Email/Password)
/// so SOLAR PLANNER PRO can directly read & write the same Firestore collections
/// as SOLAR PLANNER.
Future<FirebaseAuthUser?> showFirebaseCloudSignInDialog(
  BuildContext context,
  AppState state,
) {
  return showDialog<FirebaseAuthUser?>(
    context: context,
    builder: (ctx) => _FirebaseCloudSignInDialog(state: state),
  );
}

class _FirebaseCloudSignInDialog extends StatefulWidget {
  final AppState state;
  const _FirebaseCloudSignInDialog({required this.state});

  @override
  State<_FirebaseCloudSignInDialog> createState() => _FirebaseCloudSignInDialogState();
}

class _FirebaseCloudSignInDialogState extends State<_FirebaseCloudSignInDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String _status = '';
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    final existingEmail = widget.state.firebaseUser?.email ??
        widget.state.account?.email ??
        widget.state.profile.email;
    if (existingEmail.isNotEmpty) _email.text = existingEmail;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _googleSignIn() async {
    setState(() {
      _busy = true;
      _ok = false;
      _status = 'Opening Google Sign-In in your browser...';
    });
    final res = await widget.state.signInFirebaseGoogle();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = res.ok;
      _status = res.message;
    });
    if (res.ok && res.user != null && res.user!.canWriteFirestore) {
      Navigator.of(context).pop(res.user);
    }
  }

  Future<void> _emailSignIn({required bool register}) async {
    setState(() {
      _busy = true;
      _ok = false;
      _status = register ? 'Creating Firebase Cloud account...' : 'Signing in with Firebase...';
    });
    final res = register
        ? await widget.state.registerFirebaseEmail(_email.text, _password.text)
        : await widget.state.signInFirebaseEmail(_email.text, _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = res.ok;
      _status = res.message;
    });
    if (res.ok && res.user != null && res.user!.canWriteFirestore) {
      Navigator.of(context).pop(res.user);
    }
  }

  Future<void> _refreshVerification() async {
    setState(() {
      _busy = true;
      _status = 'Checking email verification...';
    });
    await widget.state.refreshFirebaseUserStatus();
    if (!mounted) return;
    final u = widget.state.firebaseUser;
    setState(() {
      _busy = false;
      _ok = u != null && u.canWriteFirestore;
      _status = widget.state.firebaseAuthMessage;
    });
    if (u != null && u.canWriteFirestore) {
      Navigator.of(context).pop(u);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final serverUrl = OrgSyncService.resolveEffectiveServerUrl(s.prefs.backendUrl);
    final unverified = s.firebaseUser != null && !s.firebaseUser!.emailVerified;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: const Row(
        children: [
          Icon(Icons.cloud_done_outlined, size: 22),
          SizedBox(width: 8),
          Expanded(child: Text('Firebase Cloud Sign-In', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Connect your verified Google or Firebase account to enable direct real-time Firestore sync (same database as SOLAR PLANNER: ${FirebaseAppConfig.projectId}).',
                style: TextStyle(color: C.mute, fontSize: 12.5, height: 1.4),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy ? null : _googleSignIn,
                style: FilledButton.styleFrom(
                  backgroundColor: C.orange,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                icon: const Icon(Icons.login_rounded, size: 19),
                label: Text(_busy ? 'Waiting for Google Sign-In...' : 'Continue with Google'),
              ),
              if (serverUrl.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Uses PRO server bridge: $serverUrl/firebase-auth-bridge',
                  style: TextStyle(color: C.mute, fontSize: 11),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Divider(color: C.line)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text('or Firebase Email', style: TextStyle(color: C.mute, fontSize: 11.5)),
                  ),
                  Expanded(child: Divider(color: C.line)),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: plainField().copyWith(hintText: 'you@company.com'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: plainField().copyWith(hintText: 'Password (min 6 characters)'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => _emailSignIn(register: false),
                      child: const Text('Email Sign In'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => _emailSignIn(register: true),
                      child: const Text('Create Account'),
                    ),
                  ),
                ],
              ),
              if (unverified) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _refreshVerification,
                  icon: const Icon(Icons.verified_user_outlined, size: 17),
                  label: const Text('I Verified My Email — Refresh'),
                ),
              ],
              if (_status.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _ok ? C.green.withValues(alpha: 0.12) : C.chip,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _ok ? C.green : C.line),
                  ),
                  child: Text(
                    _status,
                    style: TextStyle(
                      color: _ok ? C.green : C.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(widget.state.firebaseUser),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
