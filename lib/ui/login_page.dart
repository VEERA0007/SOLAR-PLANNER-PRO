import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/accounts.dart';
import '../core/firebase_config.dart';
import '../core/firebase_service.dart';
import 'firebase_auth_dialog.dart';
import '../core/store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Sign-in: choose Customer or Employee, enter the mobile number, then the OTP.
class LoginPage extends StatefulWidget {
  final AppState state;
  const LoginPage({super.key, required this.state});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  UserRole role = UserRole.customer;
  final mobile = TextEditingController();
  final otp = TextEditingController();
  bool otpStep = false;
  String error = '';
  bool busy = false;
  int _logoTaps = 0;

  @override
  void dispose() {
    mobile.dispose();
    otp.dispose();
    super.dispose();
  }

  String get _roleName => role == UserRole.customer ? 'Customer' : 'Employee';

  void _continue() {
    final m = normalizeMobile(mobile.text);
    if (m.length != 10) {
      setState(() => error = 'Enter your 10-digit mobile number.');
      return;
    }
    final a = accountFor(m);
    if (a != null) {
      if (!a.active) {
        setState(() => error = 'This account is currently disabled. Please contact Gen Solar Admin.');
        return;
      }
      if (a.role != role) {
        setState(() => error = 'This number is registered as ${a.role == UserRole.customer ? 'a Customer' : 'an Employee'}. Choose ${a.role == UserRole.customer ? 'Customer' : 'Employee'} above.');
        return;
      }
    }
    // Both locally registered accounts and remotely Admin-provisioned Firebase accounts advance to OTP.
    setState(() {
      error = '';
      otpStep = true;
      otp.clear();
    });
  }

  Future<void> _verify() async {
    final m = normalizeMobile(mobile.text);
    final localAcc = accountFor(m);
    if (localAcc != null) {
      // Keep synchronous local verification for instant offline login & widget test timing.
      final a = verifyLogin(mobile.text, otp.text);
      if (a == null || a.role != role) {
        setState(() => error = 'That OTP is not correct. Please try again.');
        return;
      }
      setState(() => busy = true);
      widget.state.login(a);
      return;
    }

    // Remote multi-branch sign-in via Firebase Firestore auth_login_tickets (zero manual server setup).
    setState(() {
      busy = true;
      error = '';
    });
    final remoteAcc = await FirebaseService.verifyHashedLoginTicket(
      role: role,
      mobile: m,
      pin: otp.text,
    );
    if (!mounted) return;
    if (remoteAcc == null) {
      setState(() {
        busy = false;
        error = 'That OTP is not correct or account is not registered. Please contact Gen Solar Admin.';
      });
      return;
    }
    await widget.state.saveDirectoryAccount(remoteAcc);
    if (!mounted) return;
    widget.state.login(remoteAcc);
  }

  Future<void> _openAdminLoginDialog() async {
    final mobCtrl = TextEditingController(text: kDefaultAdminAccount.mobile);
    final pinCtrl = TextEditingController();
    String dlgErr = '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Row(children: [
            Icon(Icons.admin_panel_settings_outlined, size: 22),
            SizedBox(width: 8),
            Text('Admin Portal Sign In', style: TextStyle(fontWeight: FontWeight.w800)),
          ]),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                controller: mobCtrl,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
                decoration: plainField().copyWith(labelText: 'Admin Mobile', prefixText: '+91 '),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pinCtrl,
                autofocus: true,
                obscureText: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                decoration: plainField().copyWith(labelText: 'Admin PIN'),
              ),
              if (dlgErr.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(dlgErr, style: TextStyle(color: C.red, fontSize: 12.5, fontWeight: FontWeight.w700)),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final a = verifyLogin(mobCtrl.text, pinCtrl.text);
                if (a == null || a.role != UserRole.admin) {
                  setDlg(() => dlgErr = 'Invalid Admin mobile or PIN.');
                  return;
                }
                Navigator.pop(ctx);
                widget.state.login(a);
              },
              child: const Text('Sign In'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _continueWithGoogleOrEmail() async {
    final user = await showFirebaseCloudSignInDialog(context, widget.state);
    if (!mounted || user == null || user.uid.isEmpty) return;

    final cleanEmail = user.email.trim().toLowerCase();
    Account? matched;
    if (cleanEmail.isNotEmpty) {
      for (final a in allRegisteredAccounts) {
        if (a.active && a.email.trim().toLowerCase() == cleanEmail) {
          matched = a;
          break;
        }
      }
      if (matched == null && cleanEmail == FirebaseAppConfig.adminEmail) {
        matched = kDefaultAdminAccount;
      }
    }

    if (matched != null) {
      widget.state.login(matched);
      return;
    }

    final fallbackMobile = role == UserRole.employee ? '9533334645' : '9052840543';
    final fallbackAcc = Account(
      id: 'fb_${user.uid}',
      role: role,
      mobile: fallbackMobile,
      otp: '',
      active: true,
      name: user.displayName.isNotEmpty ? user.displayName : (cleanEmail.isNotEmpty ? cleanEmail.split('@').first : 'Solar User'),
      designation: role == UserRole.employee ? 'Solar Engineer' : '',
      email: user.email,
    );
    widget.state.login(fallbackAcc);
  }

  Widget _roleChip(UserRole r, IconData icon, String label) {
    final on = role == r;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          role = r;
          error = '';
          otpStep = false;
          otp.clear();
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: on ? C.orange : C.card2,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: on ? C.orange : C.line),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 20, color: on ? Colors.white : C.mute),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: on ? Colors.white : C.text)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(
                  child: GestureDetector(
                    onTap: () {
                      _logoTaps++;
                      if (_logoTaps >= 5) {
                        _logoTaps = 0;
                        _openAdminLoginDialog();
                      }
                    },
                    child: Container(
                      width: 78,
                      height: 78,
                      decoration: BoxDecoration(color: C.chipSun, shape: BoxShape.circle, border: Border.all(color: C.line)),
                      child: Icon(Icons.wb_sunny_rounded, color: C.sun, size: 44),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Solar Planner Pro', textAlign: TextAlign.center, style: TextStyle(fontSize: 27, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text('Gen Solar · Cloud & Offline EPC Suite', textAlign: TextAlign.center, style: TextStyle(color: C.mute, fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 26),
                Panel(
                  radius: 26,
                  padding: const EdgeInsets.all(18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Text('Sign in', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    Row(children: [
                      _roleChip(UserRole.customer, Icons.person_outline, 'Customer'),
                      const SizedBox(width: 10),
                      _roleChip(UserRole.employee, Icons.badge_outlined, 'Employee'),
                    ]),
                    const FieldLabel('Mobile number', icon: Icons.phone_outlined),
                    TextField(
                      controller: mobile,
                      enabled: !otpStep,
                      keyboardType: TextInputType.phone,
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(14)],
                      onSubmitted: (_) => otpStep ? null : _continue(),
                      decoration: plainField().copyWith(prefixText: '+91  '),
                    ),
                    if (otpStep) ...[
                      const FieldLabel('One-time password (OTP)', icon: Icons.lock_outline),
                      TextField(
                        controller: otp,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        obscureText: true,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        onSubmitted: (_) => _verify(),
                        decoration: plainField(),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () => setState(() {
                            otpStep = false;
                            error = '';
                          }),
                          child: const Text('Change number'),
                        ),
                      ),
                    ],
                    if (error.isNotEmpty)
                      Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: C.red.withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: C.red.withValues(alpha: .45)),
                        ),
                        child: Text(error, style: TextStyle(color: C.red, fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: busy ? null : (otpStep ? _verify : _continue),
                      style: FilledButton.styleFrom(
                        backgroundColor: C.orange,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      child: Text(otpStep ? 'Verify & sign in as $_roleName' : 'Continue', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    ),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(child: Divider(color: C.line)),
                      Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text('or', style: TextStyle(color: C.mute, fontSize: 12.5))),
                      Expanded(child: Divider(color: C.line)),
                    ]),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: busy ? null : _continueWithGoogleOrEmail,
                      icon: const Icon(Icons.cloud_done_outlined, size: 20),
                      label: const Text('Continue with Google / Email'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: C.text,
                        minimumSize: const Size.fromHeight(50),
                        side: BorderSide(color: C.line),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('Direct Firebase Cloud & Firestore sync', textAlign: TextAlign.center, style: TextStyle(color: C.mute, fontSize: 11.5)),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: _openAdminLoginDialog,
                      icon: Icon(Icons.admin_panel_settings_outlined, size: 16, color: C.mute),
                      label: Text('Admin Portal', style: TextStyle(color: C.mute, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
