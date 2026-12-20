import 'dart:io' show File, Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../core/accounts.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/media_cache.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'inv_widgets.dart';
import 'photo.dart';
import 'photo_crop_dialog.dart';
import 'theme.dart';
import 'widgets.dart';

/// Profile. Values come from the account record and from the connected inverter, so they are
/// read-only. The only thing an employee can change here is the profile photo.
Future<void> showProfileDialog(BuildContext context, AppState s) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => s.isEmployee ? _EmployeeProfile(state: s) : _CustomerProfile(state: s),
      ),
    );

String fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String _or(String v) => v.trim().isEmpty ? 'NA' : v.trim();

Widget _shell(BuildContext context, {required Widget header, required List<Widget> body, TabController? tabs, List<String>? labels}) {
  return Scaffold(
    backgroundColor: C.bg,
    body: SafeArea(
      child: Column(children: [
        Container(
          color: C.card,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back),
              tooltip: 'Back',
            ),
            const SizedBox(width: 4),
            Expanded(child: header),
          ]),
        ),
        Divider(color: C.line, height: 1),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(children: [
                if (tabs != null && labels != null)
                  Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 0), child: PillTabs(controller: tabs, labels: labels)),
                Expanded(
                  child: tabs != null
                      ? TabBarView(controller: tabs, children: body)
                      : ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), children: body),
                ),
              ]),
            ),
          ),
        ),
        Divider(color: C.line, height: 1),
        Container(
          color: C.card,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(backgroundColor: C.chip, foregroundColor: C.text, minimumSize: const Size.fromHeight(48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ),
      ]),
    ),
  );
}

Widget _closeBtn(BuildContext context) => Material(
      color: C.chip,
      shape: const CircleBorder(),
      child: InkWell(customBorder: const CircleBorder(), onTap: () => Navigator.pop(context), child: const SizedBox(width: 42, height: 42, child: Icon(Icons.close, size: 20))),
    );

Widget _lockNote(String text) => Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: C.chipBlue, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(Icons.lock_outline, size: 16, color: C.sky),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: C.sky, fontSize: 12))),
      ]),
    );

// =====================================================================================
// Customer
// =====================================================================================
class _CustomerProfile extends StatefulWidget {
  final AppState state;
  const _CustomerProfile({required this.state});
  @override
  State<_CustomerProfile> createState() => _CustomerProfileState();
}

class _CustomerProfileState extends State<_CustomerProfile> with SingleTickerProviderStateMixin {
  late final TabController tabs = TabController(length: 2, vsync: this);
  bool busy = false;
  String msg = '';
  AppState get s => widget.state;

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  Future<void> _uploadCustomerPhoto(ImageSource src) async {
    setState(() {
      busy = true;
      msg = '';
    });
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 1400, imageQuality: 90, preferredCameraDevice: CameraDevice.front);
      if (x == null) return;
      final rawBytes = await x.readAsBytes();
      if (!mounted) return;
      final cropped = await showPhotoCropDialog(context, rawBytes, title: 'Crop Customer Profile Photo');
      if (cropped == null || !mounted) return;
      final croppedFile = XFile.fromData(cropped, mimeType: 'image/png', name: 'customer_profile.png');
      final old = s.customerPhoto;
      final saved = await MediaCacheService.cacheCapturedImage(
        file: croppedFile,
        id: 'cust_profile_${s.loginMobile}_${DateTime.now().millisecondsSinceEpoch}',
        category: 'profile',
        ownerMobile: s.loginMobile,
        serverBaseUrl: OrgSyncService.resolveEffectiveServerUrl(s.prefs.backendUrl),
        authRole: s.role?.name ?? '',
        ticketHash: s.syncTicketHash,
      );
      if (!kIsWeb && old.isNotEmpty && !old.startsWith('data:') && old != saved) {
        try { File(old).deleteSync(); } catch (_) {}
      }
      s.setCustomerPhoto(saved);
      if (mounted) setState(() => msg = 'Photo updated.');
    } catch (_) {
      if (mounted) setState(() => msg = 'Could not read the photo. Allow Camera / Photos permission.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _customerPhotoMenu() {
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (isMobile)
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () { Navigator.pop(ctx); _uploadCustomerPhoto(ImageSource.camera); }),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose & crop photo'), onTap: () { Navigator.pop(ctx); _uploadCustomerPhoto(ImageSource.gallery); }),
          if (s.customerPhoto.isNotEmpty)
            ListTile(leading: Icon(Icons.delete_outline, color: C.red), title: Text('Remove photo', style: TextStyle(color: C.red)), onTap: () { Navigator.pop(ctx); s.setCustomerPhoto(''); setState(() => msg = 'Photo removed.'); }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = s.profile;
    final a = s.account;
    final snap = s.inverterSnap;
    final name = _or(a?.name.isNotEmpty == true ? a!.name : p.name);
    final owner = ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), children: [
      _lockNote('These details are fixed. Contact Gensolar to change them.'),
      SectionCard(
        child: Column(children: [
          InfoRow('Name', name),
          InfoRow('Service number (USC)', _or(a?.usc.isNotEmpty == true ? a!.usc : p.serviceNo)),
          InfoRow('Mobile', '+91 ${s.loginMobile}'),
          InfoRow('PIN code', _or(a?.pin.isNotEmpty == true ? a!.pin : p.pin)),
          InfoRow('Email', _or(a?.email.isNotEmpty == true ? a!.email : p.email)),
          InfoRow('Address', _or(a?.address.isNotEmpty == true ? a!.address : p.address)),
        ]),
      ),
    ]);

    final plant = ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), children: [
      _lockNote(snap == null ? 'Connect your inverter on Home to fill in the plant details.' : 'Plant details are read from your inverter portal.'),
      if (snap != null) InverterSpecCard(snap: snap) else SectionCard(
        icon: Icons.memory_outlined,
        title: 'Inverter model & specification',
        child: Column(children: const [
          InfoRow('Manufacturer', 'NA'),
          InfoRow('Model', 'NA'),
          InfoRow('Serial number', 'NA'),
          InfoRow('Rated power', 'NA'),
        ]),
      ),
      SectionCard(
        icon: Icons.solar_power_outlined,
        title: 'Plant',
        child: Column(children: [
          InfoRow('System capacity', snap != null && snap.ratedKw > 0 ? '${fmtTrim2(snap.ratedKw)} kWp' : 'NA'),
          InfoRow('Commissioned', _or(p.commission)),
          InfoRow('Warranty ends', p.warrantyEnds == null ? 'NA' : fmtDate(p.warrantyEnds!)),
          InfoRow('Lifetime generation', snap == null ? 'NA' : '${groupIndian(snap.totalKwh)} kWh'),
        ]),
      ),
    ]);

    final custImg = photoImage(s.customerPhoto);
    return _shell(
      context,
      header: Row(children: [
        GestureDetector(
          onTap: busy ? null : _customerPhotoMenu,
          child: Stack(clipBehavior: Clip.none, children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: const Color(0xFF2563EB),
              backgroundImage: custImg,
              child: custImg == null ? const Icon(Icons.person_outline, color: Colors.white, size: 28) : null,
            ),
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(color: C.sky, shape: BoxShape.circle, border: Border.all(color: C.card, width: 2)),
                child: busy
                    ? const Padding(padding: EdgeInsets.all(4), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.photo_camera, size: 13, color: Colors.white),
              ),
            ),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name == 'NA' ? 'Customer profile' : name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
            Text('Customer · +91 ${s.loginMobile}', style: TextStyle(color: C.mute, fontSize: 13)),
            if (msg.isNotEmpty) Text(msg, style: TextStyle(color: C.sky, fontSize: 12)),
          ]),
        ),
        _closeBtn(context),
      ]),
      tabs: tabs,
      labels: const ['Owner', 'Plant'],
      body: [owner, plant],
    );
  }
}

// =====================================================================================
// Employee (Editable Personal Info + Read-Only Official Info + 5-Tier Hierarchy)
// =====================================================================================
class _EmployeeProfile extends StatefulWidget {
  final AppState state;
  const _EmployeeProfile({required this.state});
  @override
  State<_EmployeeProfile> createState() => _EmployeeProfileState();
}

class _EmployeeProfileState extends State<_EmployeeProfile> with SingleTickerProviderStateMixin {
  late final TabController tabs = TabController(length: 2, vsync: this);
  late final TextEditingController fullNameCtrl;
  late final TextEditingController personalPhoneCtrl;
  late final TextEditingController personalEmailCtrl;
  late final TextEditingController personalAddrCtrl;
  late final TextEditingController bloodCtrl;
  late final TextEditingController emergencyCtrl;
  bool busy = false;
  String msg = '';
  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    final a = s.account;
    final p = s.emp.personalInfo;
    fullNameCtrl = TextEditingController(text: p.fullName.isNotEmpty ? p.fullName : (a?.name ?? ''));
    personalPhoneCtrl = TextEditingController(text: p.personalPhone);
    personalEmailCtrl = TextEditingController(text: p.personalEmail.isNotEmpty ? p.personalEmail : (a?.email ?? ''));
    personalAddrCtrl = TextEditingController(text: p.personalAddress);
    bloodCtrl = TextEditingController(text: p.bloodGroup);
    emergencyCtrl = TextEditingController(text: p.emergencyContact.isNotEmpty ? p.emergencyContact : (a?.emergencyContact ?? ''));
  }

  @override
  void dispose() {
    tabs.dispose();
    fullNameCtrl.dispose();
    personalPhoneCtrl.dispose();
    personalEmailCtrl.dispose();
    personalAddrCtrl.dispose();
    bloodCtrl.dispose();
    emergencyCtrl.dispose();
    super.dispose();
  }

  void _savePersonal() {
    s.emp.savePersonalInfo(EmployeePersonalInfo(
      fullName: fullNameCtrl.text.trim(),
      personalPhone: personalPhoneCtrl.text.trim(),
      personalEmail: personalEmailCtrl.text.trim(),
      personalAddress: personalAddrCtrl.text.trim(),
      bloodGroup: bloodCtrl.text.trim(),
      emergencyContact: emergencyCtrl.text.trim(),
    ));
    setState(() => msg = 'Personal details saved.');
    toast(context, 'Personal information updated');
  }

  Future<void> _upload(ImageSource src) async {
    setState(() {
      busy = true;
      msg = '';
    });
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 1400, imageQuality: 90, preferredCameraDevice: CameraDevice.front);
      if (x == null) return;
      final rawBytes = await x.readAsBytes();
      if (!mounted) return;
      final cropped = await showPhotoCropDialog(context, rawBytes, title: 'Crop Employee Profile Photo');
      if (cropped == null || !mounted) return;
      final croppedFile = XFile.fromData(cropped, mimeType: 'image/png', name: 'employee_profile.png');
      final old = s.emp.photo;
      final saved = await MediaCacheService.cacheCapturedImage(
        file: croppedFile,
        id: 'profile_${s.loginMobile}_${DateTime.now().millisecondsSinceEpoch}',
        category: 'profile',
        ownerMobile: s.loginMobile,
        serverBaseUrl: OrgSyncService.resolveEffectiveServerUrl(s.prefs.backendUrl),
        authRole: s.role?.name ?? '',
        ticketHash: s.syncTicketHash,
      );
      if (!kIsWeb && old.isNotEmpty && !old.startsWith('data:') && old != saved) {
        try { File(old).deleteSync(); } catch (_) {}
      }
      s.emp.setPhoto(saved);
      if (mounted) setState(() => msg = 'Photo updated.');
    } catch (_) {
      if (mounted) setState(() => msg = 'Could not read the photo. Allow Camera / Photos permission.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _photoMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () { Navigator.pop(ctx); _upload(ImageSource.camera); }),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose & crop photo'), onTap: () { Navigator.pop(ctx); _upload(ImageSource.gallery); }),
          if (s.emp.photo.isNotEmpty)
            ListTile(leading: Icon(Icons.delete_outline, color: C.red), title: Text('Remove photo', style: TextStyle(color: C.red)), onTap: () { Navigator.pop(ctx); s.emp.setPhoto(''); }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = s.account;
    final img = photoImage(s.emp.photo);
    final me = a?.designation ?? '';
    final displayName = s.emp.personalInfo.fullName.isNotEmpty
        ? s.emp.personalInfo.fullName
        : ((a?.name.isNotEmpty ?? false) ? a!.name : 'Employee');

    final details = ListenableBuilder(
      listenable: s.emp,
      builder: (context, _) => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionCard(
          icon: Icons.person_outline,
          title: 'Personal Information (Editable)',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: fullNameCtrl, decoration: plainField().copyWith(labelText: 'Full Name')),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: personalPhoneCtrl, keyboardType: TextInputType.phone, decoration: plainField().copyWith(labelText: 'Personal Phone'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: bloodCtrl, decoration: plainField().copyWith(labelText: 'Blood Group'))),
            ]),
            const SizedBox(height: 10),
            TextField(controller: personalEmailCtrl, keyboardType: TextInputType.emailAddress, decoration: plainField().copyWith(labelText: 'Personal Email')),
            const SizedBox(height: 10),
            TextField(controller: personalAddrCtrl, maxLines: 2, decoration: plainField().copyWith(labelText: 'Personal Address')),
            const SizedBox(height: 10),
            TextField(controller: emergencyCtrl, decoration: plainField().copyWith(labelText: 'Emergency Contact')),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _savePersonal,
              icon: const Icon(Icons.save_outlined, size: 18),
              label: const Text('Save Personal Info', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(46)),
            ),
          ]),
        ),
        SectionCard(
          icon: Icons.badge_outlined,
          title: 'Official Information',
          child: Column(children: [
            InfoRow('Company Mobile', '+91 ${s.loginMobile}'),
            InfoRow('Designation', _or(a?.designation ?? '')),
            InfoRow('Email', _or(a?.email ?? '')),
            InfoRow('Employee ID', _or(a?.employeeId ?? '')),
            InfoRow('Department', _or(a?.department ?? '')),
            InfoRow('Branch / office', _or(a?.branch ?? '')),
            InfoRow('Reporting to', _or(a?.reportingTo ?? '')),
            InfoRow('Date of joining', _or(a?.joined ?? '')),
          ]),
        ),
      ])),
    );

    final hier = ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text('Hierarchy: BDE → Sales Manager → Vice President → CEO → MD', style: TextStyle(color: C.mute, fontWeight: FontWeight.w700, fontSize: 12.5)),
      ),
      for (var i = 0; i < kHierarchy.length; i++)
        _HierRow(
          title: kHierarchy[i],
          level: i,
          last: i == kHierarchy.length - 1,
          you: kHierarchy[i].toLowerCase() == me.toLowerCase(),
        ),
    ]);

    return _shell(
      context,
      header: Row(children: [
        GestureDetector(
          onTap: busy ? null : _photoMenu,
          child: Stack(clipBehavior: Clip.none, children: [
            CircleAvatar(radius: 32, backgroundColor: C.card2, backgroundImage: img, child: img == null ? Icon(Icons.person, size: 34, color: C.mute) : null),
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(color: C.orange, shape: BoxShape.circle, border: Border.all(color: C.card, width: 2)),
                child: busy ? const Padding(padding: EdgeInsets.all(5), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.photo_camera, size: 14, color: Colors.white),
              ),
            ),
          ]),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(displayName, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
            Text(me.isEmpty ? '+91 ${s.loginMobile}' : '$me · +91 ${s.loginMobile}', style: TextStyle(color: C.mute, fontSize: 13), overflow: TextOverflow.ellipsis),
            if (msg.isNotEmpty) Text(msg, style: TextStyle(color: C.sky, fontSize: 12)),
          ]),
        ),
        _closeBtn(context),
      ]),
      tabs: tabs,
      labels: const ['Profile', 'Hierarchy'],
      body: [details, hier],
    );
  }
}

class _HierRow extends StatelessWidget {
  final String title;
  final int level;
  final bool last, you;
  const _HierRow({required this.title, required this.level, required this.last, required this.you});
  @override
  Widget build(BuildContext context) {
    final c = you ? C.orange : C.sky;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 30,
          child: Column(children: [
            Container(width: 14, height: 14, margin: const EdgeInsets.only(top: 14), decoration: BoxDecoration(shape: BoxShape.circle, color: you ? c : Colors.transparent, border: Border.all(color: c, width: 2))),
            if (!last) Expanded(child: Container(width: 2, color: C.line)),
          ]),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: you ? c.withValues(alpha: .12) : C.card2, borderRadius: BorderRadius.circular(16), border: Border.all(color: you ? c : C.line)),
            child: Row(children: [
              Expanded(child: Text(title, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: you ? c : null))),
              Text('L${kHierarchy.length - level}', style: TextStyle(color: C.mute, fontSize: 11.5, fontWeight: FontWeight.w700)),
              if (you) ...[const SizedBox(width: 8), const Tag('You', Colors.orange)],
            ]),
          ),
        ),
      ]),
    );
  }
}
