import 'dart:convert';
import 'dart:io' show File, Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart' show CameraDevice, ImagePicker, ImageSource;
import 'package:share_plus/share_plus.dart';
import '../core/accounts.dart';
import '../core/attendance_logic.dart';
import '../core/emp_data.dart';
import '../core/backend_service.dart';
import '../core/cloud_otp_service.dart';
import '../core/media_cache.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'photo.dart';
import 'photo_crop_dialog.dart';
import 'theme.dart';
import 'widgets.dart';

/// Full Admin Portal for managing Customer & Employee accounts, access PINs,
/// active status, and assigned customer solar plant bindings.
class AdminPortalPage extends StatefulWidget {
  final AppState state;
  const AdminPortalPage({super.key, required this.state});

  @override
  State<AdminPortalPage> createState() => _AdminPortalPageState();
}

class _AdminPortalPageState extends State<AdminPortalPage> {
  UserRole _tab = UserRole.customer;
  String _search = '';
  bool _syncing = false;
  bool _photoBusy = false;
  String _serverAdminToken = '';
  bool _excelBusy = false;
  Map<String, dynamic>? _excelSummary;

  AppState get s => widget.state;

  List<Account> get _filtered {
    final list = _tab == UserRole.customer ? s.directory.customers : s.directory.employees;
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list.where((a) {
      return a.name.toLowerCase().contains(q) ||
          a.mobile.contains(q) ||
          a.usc.toLowerCase().contains(q) ||
          a.designation.toLowerCase().contains(q) ||
          a.assignedPlantName.toLowerCase().contains(q);
    }).toList();
  }


  Future<void> _unlockServerExcel() async {
    final serverUrl = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl, forceProbe: true);
    if (serverUrl.isEmpty) {
      toast(context, 'Set your Standalone Server URL in Settings first.');
      return;
    }
    final pwdCtrl = TextEditingController();
    final pwd = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unlock Server Excel Vault', style: TextStyle(fontWeight: FontWeight.w800)),
        content: TextField(
          controller: pwdCtrl,
          obscureText: true,
          decoration: plainField().copyWith(labelText: 'Server Admin Password'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, pwdCtrl.text.trim()),
            child: const Text('Unlock'),
          ),
        ],
      ),
    );
    if (pwd == null || pwd.isEmpty || !mounted) return;
    setState(() => _excelBusy = true);
    final res = await BackendService.adminServerLogin(rawBaseUrl: serverUrl, password: pwd);
    if (!mounted) return;
    if (!res.ok) {
      setState(() => _excelBusy = false);
      toast(context, res.error);
      return;
    }
    _serverAdminToken = res.token;
    final sum = await BackendService.fetchAdminServerExcelSummary(
      rawBaseUrl: serverUrl,
      adminToken: _serverAdminToken,
    );
    if (!mounted) return;
    setState(() {
      _excelSummary = sum;
      _excelBusy = false;
    });
    toast(context, 'Connected to server Excel storage (inverters.xlsx, customers.xlsx, employees.xlsx).');
  }

  Future<void> _reloadServerExcelFromDisk() async {
    final serverUrl = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl, forceProbe: true);
    if (serverUrl.isEmpty || _serverAdminToken.isEmpty) return;
    setState(() => _excelBusy = true);
    final res = await BackendService.reloadAdminServerExcelFromDisk(
      rawBaseUrl: serverUrl,
      adminToken: _serverAdminToken,
    );
    final sum = await BackendService.fetchAdminServerExcelSummary(
      rawBaseUrl: serverUrl,
      adminToken: _serverAdminToken,
    );
    if (!mounted) return;
    setState(() {
      _excelSummary = sum;
      _excelBusy = false;
    });
    toast(context, res.message);
  }

  Future<void> _openAddServerInverterDialog() async {
    final serverUrl = await OrgSyncService.resolveReachableServerUrl(s.prefs.backendUrl, forceProbe: true);
    if (serverUrl.isEmpty || _serverAdminToken.isEmpty) {
      toast(context, 'Unlock Server Excel Vault first.');
      return;
    }
    final nameCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final custMobCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    final cityCtrl = TextEditingController(text: s.site.city);
    final capCtrl = TextEditingController();
    String brand = 'soliscloud';
    String formErr = '';
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final capErr = validateNumText(capCtrl.text, min: 0.1, max: 50000, allowZero: false, required: true);
            return Scaffold(
              backgroundColor: C.bg,
              appBar: AppBar(
                backgroundColor: C.card,
                surfaceTintColor: Colors.transparent,
                title: const Text('Add Inverter to Server Excel', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              body: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
                      children: [
                        TextField(controller: nameCtrl, decoration: plainField().copyWith(labelText: 'Plant Name *')),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          initialValue: kInverterBrands.any((b) => b.$1 == brand) ? brand : kInverterBrands.first.$1,
                          decoration: plainField().copyWith(labelText: 'Inverter Brand'),
                          items: [for (final b in kInverterBrands) DropdownMenuItem(value: b.$1, child: Text(b.$2))],
                          onChanged: (v) => setDlg(() => brand = v ?? brand),
                        ),
                        const SizedBox(height: 10),
                        TextField(controller: userCtrl, decoration: plainField().copyWith(labelText: 'Portal Email / Username')),
                        const SizedBox(height: 10),
                        TextField(controller: passCtrl, obscureText: true, decoration: plainField().copyWith(labelText: 'Portal Password (encrypted on server)')),
                        const SizedBox(height: 10),
                        TextField(controller: custMobCtrl, keyboardType: TextInputType.phone, decoration: plainField().copyWith(labelText: 'Linked Customer 10-Digit Mobile')),
                        const SizedBox(height: 10),
                        TextField(controller: addrCtrl, decoration: plainField().copyWith(labelText: 'Plant Site Address')),
                        const SizedBox(height: 10),
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(child: TextField(controller: cityCtrl, decoration: plainField().copyWith(labelText: 'City'))),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: capCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setDlg(() {}),
                              decoration: plainField(error: capErr).copyWith(labelText: 'Capacity (kWp) *', hintText: 'e.g. 5'),
                            ),
                          ),
                        ]),
                        if (formErr.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(formErr, style: TextStyle(color: C.red, fontWeight: FontWeight.w700, fontSize: 12.5)),
                          ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: () async {
                            if (nameCtrl.text.trim().isEmpty) {
                              setDlg(() => formErr = 'Enter a plant name.');
                              return;
                            }
                            if (capErr != null) {
                              setDlg(() => formErr = 'Capacity (kWp): $capErr');
                              return;
                            }
                            final r = await BackendService.saveAdminServerInverter(
                              rawBaseUrl: serverUrl,
                              adminToken: _serverAdminToken,
                              payload: {
                                'plantName': nameCtrl.text.trim(),
                                'brand': brand,
                                'authMode': 'website',
                                'portalUsername': userCtrl.text.trim(),
                                'portalPassword': passCtrl.text.trim(),
                                'customerMobile': custMobCtrl.text.replaceAll(RegExp(r'\D'), ''),
                                'locationAddress': addrCtrl.text.trim(),
                                'city': cityCtrl.text.trim(),
                                'installedCapacityKwp': double.parse(capCtrl.text.trim()),
                                'active': true,
                              },
                            );
                            if (!ctx.mounted) return;
                            if (r.ok) {
                              Navigator.pop(ctx, true);
                            } else {
                              setDlg(() => formErr = r.error);
                            }
                          },
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('Save to inverters.xlsx', style: TextStyle(fontWeight: FontWeight.w800)),
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    if (ok == true && mounted) {
      final sum = await BackendService.fetchAdminServerExcelSummary(
        rawBaseUrl: serverUrl,
        adminToken: _serverAdminToken,
      );
      if (mounted) {
        setState(() => _excelSummary = sum);
        toast(context, 'Inverter saved to server encrypted vault & inverters.xlsx.');
      }
    }
  }

  Future<void> _syncServer() async {
    setState(() => _syncing = true);
    final res = await s.syncDirectoryWithServer();
    await s.syncOrganizationData(force: true);
    if (!mounted) return;
    setState(() => _syncing = false);
    toast(context, res.message);
  }

  String _csvEsc(String v) => '"${v.replaceAll('"', '""')}"';

  Future<void> _exportDirectoryCsv(UserRole role) async {
    final list = role == UserRole.customer ? s.directory.customers : s.directory.employees;
    final sb = StringBuffer();
    if (role == UserRole.customer) {
      sb.writeln('Name,Mobile,Email,USC,PlantName,InverterBrand,InverterSerial,CapacityKW,Address,Active');
      for (final a in list) {
        sb.writeln([
          a.name, a.mobile, a.email, a.usc, a.assignedPlantName, a.assignedInverterBrand,
          a.assignedInverterSerial, a.assignedCapacityKw?.toString() ?? '', a.address, a.active ? 'Yes' : 'No',
        ].map(_csvEsc).join(','));
      }
    } else {
      sb.writeln('Name,Mobile,Email,EmployeeId,Designation,Department,Branch,CanSetOffice,AllowedModules,Active');
      for (final a in list) {
        sb.writeln([
          a.name, a.mobile, a.email, a.employeeId, a.designation, a.department, a.branch,
          a.canSetOffice ? 'Yes' : 'No', a.allowedModules.isEmpty ? 'ALL' : a.allowedModules.join('|'), a.active ? 'Yes' : 'No',
        ].map(_csvEsc).join(','));
      }
    }
    final fname = role == UserRole.customer ? 'solar_customers.csv' : 'solar_employees.csv';
    await Share.shareXFiles(
      [XFile.fromData(utf8.encode(sb.toString()), mimeType: 'text/csv', name: fname)],
      fileNameOverrides: [fname],
    );
  }

  Future<void> _exportBackupJson() async {
    final payload = {
      'exportedAt': DateTime.now().toIso8601String(),
      'customers': [for (final c in s.directory.customers) c.toJson()],
      'employees': [for (final e in s.directory.employees) e.toJson()],
    };
    final raw = const JsonEncoder.withIndent('  ').convert(payload);
    await Share.shareXFiles(
      [XFile.fromData(utf8.encode(raw), mimeType: 'application/json', name: 'solar_directory_backup.json')],
      fileNameOverrides: const ['solar_directory_backup.json'],
    );
  }

  void _openAttendanceOfficeAdmin() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _AdminAttendanceOfficePage(state: s)),
    );
  }

  void _openStorageDiagnostics() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _StorageSyncDiagnosticsPage(
          state: s,
          serverAdminToken: _serverAdminToken.isNotEmpty ? _serverAdminToken : s.centralSessionToken,
          onForceSync: _syncServer,
          onExportCustomersCsv: () => _exportDirectoryCsv(UserRole.customer),
          onExportEmployeesCsv: () => _exportDirectoryCsv(UserRole.employee),
          onExportBackupJson: _exportBackupJson,
        ),
      ),
    );
  }

  Future<void> _openEditor({Account? existing}) async {
    if (s.isOfflineRestricted) {
      toast(context, 'Connect to your laptop server before creating or editing accounts.');
      return;
    }
    final isEdit = existing != null;
    final role = existing?.role ?? _tab;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final mobileCtrl = TextEditingController(text: existing?.mobile ?? '');
    final otpCtrl = TextEditingController(text: existing?.otp ?? '');
    final emailCtrl = TextEditingController(text: existing?.email ?? '');
    final uscCtrl = TextEditingController(text: existing?.usc ?? '');
    final addrCtrl = TextEditingController(text: existing?.address ?? '');
    final plantNameCtrl = TextEditingController(text: existing?.assignedPlantName ?? '');
    final invBrandCtrl = TextEditingController(text: existing?.assignedInverterBrand ?? '');
    final invSnCtrl = TextEditingController(text: existing?.assignedInverterSerial ?? '');
    final capCtrl = TextEditingController(
      text: existing?.assignedCapacityKw != null ? existing!.assignedCapacityKw!.toString() : '',
    );
    final empIdCtrl = TextEditingController(text: existing?.employeeId ?? '');
    final deptCtrl = TextEditingController(text: existing?.department ?? 'Solar EPC & O&M');
    final branchCtrl = TextEditingController(text: existing?.branch ?? '');
    String designation = (existing?.designation.isNotEmpty ?? false)
        ? existing!.designation
        : 'BDE';
    bool canSetOffice = existing?.canSetOffice ?? false;
    bool active = existing?.active ?? true;
    final selectedModules = Set<String>.from(
      (existing?.allowedModules.isNotEmpty ?? false)
          ? existing!.allowedModules
          : [for (final m in kEmployeeModules) m.$1],
    );
    String formErr = '';
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            final capErr = role == UserRole.customer
                ? validateNumText(capCtrl.text, min: 0.1, max: 50000, allowZero: false)
                : null;
            return Scaffold(
              backgroundColor: C.bg,
              appBar: AppBar(
                backgroundColor: C.card,
                surfaceTintColor: Colors.transparent,
                title: Text(
                  '${isEdit ? 'Edit' : 'Add'} ${role == UserRole.customer ? 'Customer' : 'Employee'}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              body: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
                      children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: plainField().copyWith(labelText: 'Full Name'),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: mobileCtrl,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(10),
                        ],
                        decoration: plainField().copyWith(labelText: '10-Digit Mobile *', prefixText: '+91 '),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: otpCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        decoration: plainField().copyWith(labelText: '6-Digit Login PIN *'),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: plainField().copyWith(labelText: 'Email Address'),
                  ),
                  if (role == UserRole.customer) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: uscCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: plainField().copyWith(labelText: 'DISCOM USC / HT Service No.'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: addrCtrl,
                      maxLines: 2,
                      decoration: plainField().copyWith(labelText: 'Site Address'),
                    ),
                    const SizedBox(height: 12),
                    Text('Assigned Single Solar Plant', style: TextStyle(fontWeight: FontWeight.w800, color: C.orange, fontSize: 13)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: plantNameCtrl,
                      decoration: plainField().copyWith(labelText: 'Plant Name (e.g. Sharma 5 kW Rooftop)'),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        child: TextField(
                          controller: invBrandCtrl,
                          decoration: plainField().copyWith(labelText: 'Inverter Brand'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: capCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setDlg(() {}),
                          decoration: plainField(error: capErr).copyWith(labelText: 'Capacity (kW)', hintText: 'e.g. 5'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    TextField(
                      controller: invSnCtrl,
                      decoration: plainField().copyWith(labelText: 'Inverter Serial / Station ID'),
                    ),
                  ] else ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: kHierarchy.contains(designation) ? designation : kHierarchy.last,
                      isExpanded: true,
                      decoration: plainField().copyWith(labelText: 'Designation'),
                      items: [for (final h in kHierarchy) DropdownMenuItem(value: h, child: Text(h))],
                      onChanged: (v) => setDlg(() => designation = v ?? designation),
                    ),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(
                        child: TextField(
                          controller: empIdCtrl,
                          decoration: plainField().copyWith(labelText: 'Employee ID'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: branchCtrl,
                          decoration: plainField().copyWith(labelText: 'Branch / City'),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    TextField(
                      controller: deptCtrl,
                      decoration: plainField().copyWith(labelText: 'Department'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Can set office check-in GPS', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                      value: canSetOffice,
                      onChanged: (v) => setDlg(() => canSetOffice = v),
                    ),
                    const SizedBox(height: 8),
                    Text('Employee Module Access Permissions', style: TextStyle(fontWeight: FontWeight.w800, color: C.sky, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final mod in kEmployeeModules)
                          FilterChip(
                            label: Text(mod.$2, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            selected: selectedModules.contains(mod.$1),
                            onSelected: (on) => setDlg(() {
                              if (on) {
                                selectedModules.add(mod.$1);
                              } else if (selectedModules.length > 1) {
                                selectedModules.remove(mod.$1);
                              }
                            }),
                          ),
                      ],
                    ),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Account Active', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    value: active,
                    onChanged: (v) => setDlg(() => active = v),
                  ),
                  if (formErr.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(formErr, style: TextStyle(color: C.red, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                      flex: 4,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 6,
                      child: FilledButton.icon(
                        onPressed: () async {
                          final mob = normalizeMobile(mobileCtrl.text);
                          final pin = onlyDigits(otpCtrl.text);
                          if (mob.length != 10) {
                            setDlg(() => formErr = 'Enter a valid 10-digit mobile number.');
                            return;
                          }
                          if (pin.length < 4) {
                            setDlg(() => formErr = 'Enter a 4 to 6 digit login PIN / OTP.');
                            return;
                          }
                          if (capErr != null) {
                            setDlg(() => formErr = 'Assigned Capacity (kW): $capErr');
                            return;
                          }
                          final allSelected = selectedModules.length >= kEmployeeModules.length;
                          final acc = Account(
                            id: existing?.id ?? '${role.name}_$mob',
                            role: role,
                            mobile: mob,
                            otp: pin,
                            active: active,
                            name: nameCtrl.text.trim().isEmpty
                                ? (role == UserRole.customer ? 'Customer $mob' : 'Employee $mob')
                                : nameCtrl.text.trim(),
                            email: emailCtrl.text.trim(),
                            usc: uscCtrl.text.trim().toUpperCase(),
                            address: addrCtrl.text.trim(),
                            assignedPlantName: plantNameCtrl.text.trim(),
                            assignedInverterBrand: invBrandCtrl.text.trim(),
                            assignedInverterSerial: invSnCtrl.text.trim(),
                            assignedCapacityKw: capCtrl.text.trim().isEmpty ? null : double.parse(capCtrl.text.trim()),
                            designation: role == UserRole.employee ? designation : '',
                            employeeId: empIdCtrl.text.trim(),
                            department: deptCtrl.text.trim(),
                            branch: branchCtrl.text.trim(),
                            canSetOffice: canSetOffice,
                            allowedModules: role == UserRole.employee && !allSelected ? selectedModules.toList() : const [],
                          );
                          await s.saveDirectoryAccount(acc);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) toast(context, '${acc.name} saved');
                        },
                        icon: const Icon(Icons.save_outlined),
                        label: Text(isEdit ? 'Save Changes' : 'Create Account', style: const TextStyle(fontWeight: FontWeight.w800)),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                      ),
                    ),
                  ]),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _uploadAdminPhoto(ImageSource src) async {
    setState(() => _photoBusy = true);
    try {
      final x = await ImagePicker().pickImage(
        source: src,
        maxWidth: 1400,
        imageQuality: 90,
        preferredCameraDevice: CameraDevice.front,
      );
      if (x == null) return;
      final rawBytes = await x.readAsBytes();
      if (!mounted) return;
      final cropped = await showPhotoCropDialog(context, rawBytes, title: 'Crop Admin Profile Photo');
      if (cropped == null || !mounted) return;
      final croppedFile = XFile.fromData(cropped, mimeType: 'image/png', name: 'admin_profile.png');
      final old = s.adminPhoto;
      final saved = await MediaCacheService.cacheCapturedImage(
        file: croppedFile,
        id: 'admin_profile_${DateTime.now().millisecondsSinceEpoch}',
        category: 'profile',
        ownerMobile: s.loginMobile.isEmpty ? 'admin' : s.loginMobile,
        serverBaseUrl: OrgSyncService.resolveEffectiveServerUrl(s.prefs.backendUrl),
        authRole: s.role?.name ?? 'admin',
        ticketHash: s.syncTicketHash,
      );
      if (!kIsWeb && old.isNotEmpty && !old.startsWith('data:') && old != saved) {
        try { File(old).deleteSync(); } catch (_) {}
      }
      s.setAdminPhoto(saved);
      if (mounted) toast(context, 'Admin profile photo updated.');
    } catch (_) {
      if (mounted) toast(context, 'Could not update photo. Check Camera / Photos permission.');
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  void _adminPhotoMenu() {
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (isMobile)
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () { Navigator.pop(ctx); _uploadAdminPhoto(ImageSource.camera); },
            ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose & crop Admin photo'),
            onTap: () { Navigator.pop(ctx); _uploadAdminPhoto(ImageSource.gallery); },
          ),
          if (s.adminPhoto.isNotEmpty)
            ListTile(
              leading: Icon(Icons.delete_outline, color: C.red),
              title: Text('Remove photo', style: TextStyle(color: C.red)),
              onTap: () { Navigator.pop(ctx); s.setAdminPhoto(''); toast(context, 'Admin photo removed.'); },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final customers = s.directory.customers;
        final employees = s.directory.employees;
        final activeCount = s.directory.accounts.where((a) => a.active).length;
        final assignedPlants = customers.where((a) => a.assignedPlantName.isNotEmpty || a.assignedInverterSerial.isNotEmpty).length;
        final items = _filtered;

        return Scaffold(
          appBar: AppBar(
            title: Row(children: [
              GestureDetector(
                onTap: _photoBusy ? null : _adminPhotoMenu,
                child: Tooltip(
                  message: 'Change & crop Admin profile photo',
                  child: Stack(clipBehavior: Clip.none, children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: C.card2,
                      backgroundImage: photoImage(s.adminPhoto),
                      child: photoImage(s.adminPhoto) == null
                          ? const Icon(Icons.admin_panel_settings_outlined, size: 20)
                          : null,
                    ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(color: C.orange, shape: BoxShape.circle, border: Border.all(color: C.card, width: 1.5)),
                        child: _photoBusy
                            ? const Padding(padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white))
                            : const Icon(Icons.photo_camera, size: 9, color: Colors.white),
                      ),
                    ),
                  ]),
                ),
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text('Admin Portal', style: TextStyle(fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
              ),
            ]),
            actions: [
              IconButton(
                tooltip: 'Office Location & Attendance Approvals',
                onPressed: _openAttendanceOfficeAdmin,
                icon: Icon(Icons.event_available_outlined, color: C.orange),
              ),
              IconButton(
                tooltip: 'Storage & Sync Diagnostics',
                onPressed: _openStorageDiagnostics,
                icon: Icon(Icons.storage_outlined, color: C.sky),
              ),
              IconButton(
                tooltip: 'Export Current Tab CSV',
                onPressed: () => _exportDirectoryCsv(_tab),
                icon: Icon(Icons.download_outlined, color: C.green),
              ),
              TextButton.icon(
                onPressed: _syncing ? null : _syncServer,
                icon: _syncing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cloud_sync_outlined, size: 18),
                label: const Text('Sync'),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                onPressed: () => s.logout(),
                icon: const Icon(Icons.logout, size: 17),
                label: const Text('Sign Out'),
              ),
              const SizedBox(width: 12),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _openEditor(),
            backgroundColor: C.orange,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.person_add_alt_1),
            label: Text(_tab == UserRole.customer ? 'Add Customer' : 'Add Employee'),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 96),
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _metricTile('Customers', '${customers.length}', Icons.people_outline, C.orange),
                    _metricTile('Employees', '${employees.length}', Icons.badge_outlined, C.blue),
                    _metricTile('Active Accounts', '$activeCount', Icons.verified_user_outlined, C.green),
                    _metricTile('Assigned Plants', '$assignedPlants', Icons.solar_power_outlined, C.purple),
                  ],
                ),
                const SizedBox(height: 14),
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(Icons.table_chart_outlined, color: C.green, size: 20),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Server Excel Storage (inverters.xlsx · customers.xlsx · employees.xlsx)',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 6),
                      if (_serverAdminToken.isEmpty) ...[
                        Row(children: [
                          Expanded(
                            child: Text(
                              'Unlock Server Admin to add inverters with saved passwords and reload edited Excel files from server disk.',
                              style: TextStyle(color: C.mute, fontSize: 12),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            onPressed: _excelBusy ? null : _unlockServerExcel,
                            style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white),
                            child: Text(_excelBusy ? 'Connecting...' : 'Unlock Excel'),
                          ),
                        ]),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          OutlinedButton.icon(
                            onPressed: _openStorageDiagnostics,
                            icon: const Icon(Icons.storage_outlined, size: 16),
                            label: const Text('Storage & Sync Diagnostics'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _exportDirectoryCsv(_tab),
                            icon: const Icon(Icons.table_view_outlined, size: 16),
                            label: Text(_tab == UserRole.customer ? 'Export Customers CSV' : 'Export Employees CSV'),
                          ),
                        ]),
                      ] else ...[
                        Text(
                          'Server folder: ${(_excelSummary?['activeDataDir'] as String?) ?? './data'} · '
                          'Inverters: ${((_excelSummary?['inverters'] as List?)?.length ?? 0)}',
                          style: TextStyle(color: C.mute, fontSize: 12),
                        ),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          FilledButton.icon(
                            onPressed: _excelBusy ? null : _openAddServerInverterDialog,
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('Add Server Inverter'),
                            style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white),
                          ),
                          OutlinedButton.icon(
                            onPressed: _excelBusy ? null : _reloadServerExcelFromDisk,
                            icon: const Icon(Icons.refresh, size: 17),
                            label: const Text('Reload Edited Excel Files'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _openStorageDiagnostics,
                            icon: const Icon(Icons.storage_outlined, size: 17),
                            label: const Text('Storage & Sync Diagnostics'),
                          ),
                        ]),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: SegmentedButton<UserRole>(
                      segments: [
                        ButtonSegment(value: UserRole.customer, icon: const Icon(Icons.person_outline), label: Text('Customers (${customers.length})')),
                        ButtonSegment(value: UserRole.employee, icon: const Icon(Icons.badge_outlined), label: Text('Employees (${employees.length})')),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (v) => setState(() => _tab = v.first),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: plainField().copyWith(
                    hintText: 'Search by name, mobile, USC, designation, or plant...',
                    prefixIcon: Icon(Icons.search, color: C.mute),
                  ),
                ),
                const SizedBox(height: 14),
                if (items.isEmpty)
                  Panel(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Text(
                          'No matching ${_tab == UserRole.customer ? 'customers' : 'employees'} found.',
                          style: TextStyle(color: C.mute, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  )
                else
                  for (final a in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              CircleAvatar(
                                backgroundColor: (a.role == UserRole.customer ? C.orange : C.blue).withValues(alpha: .14),
                                child: Icon(
                                  a.role == UserRole.customer ? Icons.person : Icons.badge,
                                  color: a.role == UserRole.customer ? C.orange : C.blue,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      Flexible(
                                        child: Text(
                                          a.name.isNotEmpty ? a.name : '+91 ${a.mobile}',
                                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: (a.active ? C.green : C.red).withValues(alpha: .14),
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          a.active ? 'Active' : 'Disabled',
                                          style: TextStyle(color: a.active ? C.green : C.red, fontSize: 11, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                    ]),
                                    const SizedBox(height: 2),
                                    Text(
                                      '+91 ${a.mobile}  ·  PIN: ${a.otp}${a.designation.isNotEmpty ? '  ·  ${a.designation}' : ''}',
                                      style: TextStyle(color: C.mute, fontSize: 12.5, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: a.active,
                                onChanged: s.isOfflineRestricted
                                    ? null
                                    : (v) => s.saveDirectoryAccount(a.copyWith(active: v)),
                              ),
                              IconButton(
                                tooltip: 'Edit',
                                onPressed: () => _openEditor(existing: a),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                onPressed: () async {
                                  if (s.isOfflineRestricted) {
                                    toast(context, 'Connect to laptop server to remove accounts.');
                                    return;
                                  }
                                  await s.deleteDirectoryAccount(a);
                                  if (context.mounted) toast(context, 'Removed ${a.mobile}');
                                },
                                icon: Icon(Icons.delete_outline, color: C.red),
                              ),
                            ]),
                            if (a.usc.isNotEmpty || a.assignedPlantName.isNotEmpty || a.assignedInverterSerial.isNotEmpty) ...[
                              const Divider(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 6,
                                children: [
                                  if (a.usc.isNotEmpty) _infoTag(Icons.receipt_long, 'USC: ${a.usc}'),
                                  if (a.assignedPlantName.isNotEmpty) _infoTag(Icons.solar_power, a.assignedPlantName),
                                  if (a.assignedCapacityKw != null) _infoTag(Icons.bolt, '${a.assignedCapacityKw} kW'),
                                  if (a.assignedInverterBrand.isNotEmpty) _infoTag(Icons.memory, a.assignedInverterBrand),
                                  if (a.assignedInverterSerial.isNotEmpty) _infoTag(Icons.qr_code, 'SN: ${a.assignedInverterSerial}'),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _metricTile(String label, String val, IconData icon, Color c) => SizedBox(
        width: 170,
        child: Panel(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: c.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: c, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(val, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                Text(label, style: TextStyle(color: C.mute, fontSize: 11.5, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
      );

  Widget _infoTag(IconData icon, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: C.chip, borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: C.mute),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      );
}


/// Full-screen Storage & Cloud/Local Sync Diagnostics Panel for Administrators.
class _StorageSyncDiagnosticsPage extends StatefulWidget {
  final AppState state;
  final String serverAdminToken;
  final Future<void> Function() onForceSync;
  final Future<void> Function() onExportCustomersCsv;
  final Future<void> Function() onExportEmployeesCsv;
  final Future<void> Function() onExportBackupJson;

  const _StorageSyncDiagnosticsPage({
    required this.state,
    required this.serverAdminToken,
    required this.onForceSync,
    required this.onExportCustomersCsv,
    required this.onExportEmployeesCsv,
    required this.onExportBackupJson,
  });

  @override
  State<_StorageSyncDiagnosticsPage> createState() => _StorageSyncDiagnosticsPageState();
}

class _StorageSyncDiagnosticsPageState extends State<_StorageSyncDiagnosticsPage> {
  bool probing = false;
  String probeResult = '';
  bool syncingD1 = false;
  String d1SyncResult = '';

  Future<void> _syncD1Registry() async {
    setState(() {
      syncingD1 = true;
      d1SyncResult = 'Syncing users to Cloud D1...';
    });
    final url = await OrgSyncService.resolveReachableServerUrl(
      widget.state.prefs.backendUrl,
      forceProbe: true,
    );
    final res = await CloudOtpService.triggerD1SyncNow(
      serverUrl: url,
      adminToken: widget.serverAdminToken,
      forceFull: true,
    );
    if (!mounted) return;
    setState(() {
      syncingD1 = false;
      d1SyncResult = res.message;
    });
  }

  Future<void> _probeServer() async {
    setState(() {
      probing = true;
      probeResult = 'Probing standalone server...';
    });
    final url = await OrgSyncService.resolveReachableServerUrl(widget.state.prefs.backendUrl, forceProbe: true);
    if (!mounted) return;
    setState(() {
      probing = false;
      probeResult = url.isEmpty
          ? 'No reachable standalone server found. Running in Local + Firebase Cloud mode.'
          : 'Connected & healthy: $url';
    });
  }

  Widget _row(String k, String v, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(k, style: TextStyle(color: C.mute, fontWeight: FontWeight.w600, fontSize: 13))),
          Expanded(child: Text(v, style: TextStyle(color: color ?? C.text, fontWeight: FontWeight.w800, fontSize: 13))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final lastSyncStr = s.lastOrgSync == null
        ? 'Not synced yet'
        : '${s.lastOrgSync!.hour.toString().padLeft(2, '0')}:${s.lastOrgSync!.minute.toString().padLeft(2, '0')}:${s.lastOrgSync!.second.toString().padLeft(2, '0')}';

    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('Storage & Sync Diagnostics', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListenableBuilder(
              listenable: s,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                children: [
                  SectionCard(
                    icon: Icons.cloud_done_outlined,
                    iconColor: s.isFirebaseCloudVerified ? C.green : C.amber,
                    title: 'Firebase Cloud & Standalone Server Health',
                    tag: Tag(s.isFirebaseCloudVerified ? 'CLOUD VERIFIED' : 'LOCAL CACHE', s.isFirebaseCloudVerified ? C.green : C.amber),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _row('Firebase Auth', s.isFirebaseSignedIn ? s.firebaseUserLabel : 'Not signed in', color: s.isFirebaseSignedIn ? C.green : C.amber),
                      _row('Firestore Write Ready', s.isFirebaseCloudVerified ? 'Verified' : 'Sign in required', color: s.isFirebaseCloudVerified ? C.green : C.mute),
                      _row('Configured Server URL', s.prefs.backendUrl.isEmpty ? 'Auto-detect LAN / default' : s.prefs.backendUrl),
                      _row('Active Sync Server', s.effectiveSyncServerUrl.isEmpty ? 'Offline / Local-first' : s.effectiveSyncServerUrl, color: s.effectiveSyncServerUrl.isNotEmpty ? C.sky : C.mute),
                      _row('Last Org Sync', lastSyncStr),
                      _row('Directory Records', '${s.directory.customers.length} Customers · ${s.directory.employees.length} Employees'),
                      _row('Connected Inverters', '${s.fleet.length} plant(s)'),
                      _row('Cloud OTP Worker', s.isCloudOtpConfigured ? s.resolvedCloudOtpUrl : 'Not configured (PIN fallback active)', color: s.isCloudOtpConfigured ? C.green : C.mute),
                      if (probeResult.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(probeResult, style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ],
                      if (d1SyncResult.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(d1SyncResult, style: TextStyle(color: C.green, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ],
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.icon(
                          onPressed: () async {
                            await widget.onForceSync();
                            if (mounted) setState(() {});
                          },
                          icon: const Icon(Icons.sync, size: 18),
                          label: const Text('Force Cloud + Server Sync'),
                          style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white),
                        ),
                        OutlinedButton.icon(
                          onPressed: probing ? null : _probeServer,
                          icon: probing ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_check, size: 18),
                          label: const Text('Test Server Connection'),
                        ),
                        OutlinedButton.icon(
                          onPressed: syncingD1 ? null : _syncD1Registry,
                          icon: syncingD1 ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.verified_user_outlined, size: 18),
                          label: const Text('Sync Cloud D1 Registry'),
                        ),
                      ]),
                    ]),
                  ),
                  SectionCard(
                    icon: Icons.file_download_outlined,
                    iconColor: C.green,
                    title: 'Directory CSV & Full JSON Exports',
                    child: Wrap(spacing: 10, runSpacing: 10, children: [
                      OutlinedButton.icon(
                        onPressed: widget.onExportCustomersCsv,
                        icon: const Icon(Icons.table_view_outlined, size: 18),
                        label: Text('Export Customers CSV (${s.directory.customers.length})'),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.onExportEmployeesCsv,
                        icon: const Icon(Icons.badge_outlined, size: 18),
                        label: Text('Export Employees CSV (${s.directory.employees.length})'),
                      ),
                      FilledButton.icon(
                        onPressed: widget.onExportBackupJson,
                        icon: const Icon(Icons.backup_outlined, size: 18),
                        label: const Text('Export Full Backup JSON'),
                        style: FilledButton.styleFrom(backgroundColor: C.blue, foregroundColor: Colors.white),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AdminAttendanceOfficePage extends StatefulWidget {
  final AppState state;
  const _AdminAttendanceOfficePage({required this.state});
  @override
  State<_AdminAttendanceOfficePage> createState() => _AdminAttendanceOfficePageState();
}

class _AdminAttendanceOfficePageState extends State<_AdminAttendanceOfficePage> with SingleTickerProviderStateMixin {
  late final TabController tc = TabController(length: 3, vsync: this);
  late final TextEditingController nameCtrl = TextEditingController(text: widget.state.emp.officeName);
  late final TextEditingController latCtrl = TextEditingController(text: (widget.state.emp.officeLat ?? kDefaultOfficeLat).toStringAsFixed(6));
  late final TextEditingController lngCtrl = TextEditingController(text: (widget.state.emp.officeLng ?? kDefaultOfficeLng).toStringAsFixed(6));
  late DateTime selectedDay = DateTime.now();
  String overrideStatus = 'present';
  final TextEditingController noteCtrl = TextEditingController();
  bool locating = false;

  AppState get s => widget.state;
  EmpData get emp => s.emp;

  @override
  void dispose() {
    tc.dispose();
    nameCtrl.dispose();
    latCtrl.dispose();
    lngCtrl.dispose();
    noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _useCurrentGps() async {
    setState(() => locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) { if (mounted) toast(context, 'Enable GPS first.'); return; }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) { if (mounted) toast(context, 'Location permission denied.'); return; }
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high)).timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        latCtrl.text = pos.latitude.toStringAsFixed(6);
        lngCtrl.text = pos.longitude.toStringAsFixed(6);
      });
    } catch (_) {
      if (mounted) toast(context, 'Could not read GPS location.');
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  void _saveOffice() {
    final lat = double.tryParse(latCtrl.text.trim());
    final lng = double.tryParse(lngCtrl.text.trim());
    if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      toast(context, 'Enter valid Latitude (-90..90) and Longitude (-180..180).');
      return;
    }
    emp.setOffice(lat, lng, name: nameCtrl.text.trim().isEmpty ? 'Regional Office' : nameCtrl.text.trim());
    toast(context, 'Background office location updated.');
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(context: context, initialDate: selectedDay, firstDate: DateTime.now().subtract(const Duration(days: 365)), lastDate: DateTime.now().add(const Duration(days: 30)));
    if (d != null) setState(() => selectedDay = d);
  }

  void _applyOverride() {
    final dk = dayKey(selectedDay);
    emp.setAttendanceOverride(AttendanceOverride(day: dk, status: overrideStatus, note: noteCtrl.text.trim(), updatedBy: s.account?.name ?? 'Admin', updatedMs: DateTime.now().millisecondsSinceEpoch));
    noteCtrl.clear();
    toast(context, 'Attendance for $dk updated.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(backgroundColor: C.card, surfaceTintColor: Colors.transparent, title: const Text('Office & Attendance Admin', style: TextStyle(fontWeight: FontWeight.w800))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListenableBuilder(
              listenable: emp,
              builder: (context, _) => Column(children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: PillTabs(controller: tc, labels: const ['Office & Regularize', 'Leaves', 'Tour Bills'])),
                Expanded(
                  child: TabBarView(controller: tc, children: [
                    ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 28), children: [
                      SectionCard(
                        icon: Icons.location_on_outlined,
                        iconColor: C.orange,
                        title: 'Background Office Location (Admin Only)',
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text('Stored silently in background for 50 m office geofencing. Hidden from employees.', style: TextStyle(color: C.mute, fontSize: 12)),
                          const SizedBox(height: 10),
                          TextField(controller: nameCtrl, decoration: plainField().copyWith(labelText: 'Office Name')),
                          const SizedBox(height: 10),
                          Row(children: [
                            Expanded(child: TextField(controller: latCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: plainField().copyWith(labelText: 'Latitude'))),
                            const SizedBox(width: 10),
                            Expanded(child: TextField(controller: lngCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: plainField().copyWith(labelText: 'Longitude'))),
                          ]),
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            OutlinedButton.icon(onPressed: locating ? null : _useCurrentGps, icon: locating ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location, size: 17), label: Text(locating ? 'Reading GPS...' : 'Pin Current GPS')),
                            FilledButton.icon(onPressed: _saveOffice, icon: const Icon(Icons.save_outlined, size: 18), label: const Text('Save Office Location', style: TextStyle(fontWeight: FontWeight.w800)), style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white)),
                          ]),
                        ]),
                      ),
                      SectionCard(
                        icon: Icons.fact_check_outlined,
                        iconColor: C.green,
                        title: 'Approve Missed Punch-In / Punch-Out',
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text('Convert any missed punch-in / punch-out date into Present, Half day, Leave, Loss of pay, or Absent.', style: TextStyle(color: C.mute, fontSize: 12)),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(onPressed: _pickDay, icon: const Icon(Icons.calendar_today_outlined, size: 17), label: Text('Date: ${dateText(selectedDay)} (${dayKey(selectedDay)})')),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            initialValue: overrideStatus,
                            isExpanded: true,
                            decoration: plainField().copyWith(labelText: 'Approve / Convert Date As'),
                            items: const [
                              DropdownMenuItem(value: 'present', child: Text('Present (Full Day)')),
                              DropdownMenuItem(value: 'half_day', child: Text('Half day')),
                              DropdownMenuItem(value: 'casual', child: Text('Casual leave')),
                              DropdownMenuItem(value: 'sick', child: Text('Sick leave')),
                              DropdownMenuItem(value: 'earned', child: Text('Earned leave')),
                              DropdownMenuItem(value: 'loss_of_pay', child: Text('Loss of pay')),
                              DropdownMenuItem(value: 'absent', child: Text('Absent')),
                            ],
                            onChanged: (v) => setState(() => overrideStatus = v ?? overrideStatus),
                          ),
                          const SizedBox(height: 10),
                          TextField(controller: noteCtrl, decoration: plainField().copyWith(labelText: 'Approval Note (optional)')),
                          const SizedBox(height: 12),
                          FilledButton.icon(onPressed: _applyOverride, icon: const Icon(Icons.check_circle_outline, size: 18), label: const Text('Save Attendance Approval', style: TextStyle(fontWeight: FontWeight.w800)), style: FilledButton.styleFrom(backgroundColor: C.green, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(46))),
                          if (emp.overrides.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            for (final ov in emp.overrides.values)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${ov.day} → ${calendarStatusLabel(statusFromKey(ov.status))}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                subtitle: ov.note.isNotEmpty ? Text(ov.note, style: TextStyle(color: C.mute, fontSize: 12)) : null,
                                trailing: IconButton(icon: Icon(Icons.delete_outline, color: C.red, size: 18), onPressed: () => emp.removeAttendanceOverride(ov.day)),
                              ),
                          ],
                        ]),
                      ),
                    ]),
                    ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 28), children: [
                      if (emp.leaves.isEmpty) Panel(child: Text('No leave requests yet.', style: TextStyle(color: C.mute))),
                      for (final l in emp.leaves)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Panel(
                            radius: 18,
                            padding: const EdgeInsets.all(12),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text('${l.type} (${l.days}d)', style: const TextStyle(fontWeight: FontWeight.w800))),
                                Tag(l.status, l.status == 'Approved' ? C.green : (l.status == 'Rejected' ? C.red : C.amber)),
                              ]),
                              const SizedBox(height: 4),
                              Text('${l.from} to ${l.to} · ${l.reason}', style: TextStyle(color: C.mute, fontSize: 12.5)),
                              const SizedBox(height: 8),
                              Row(children: [
                                FilledButton(onPressed: () => emp.updateLeaveStatus(l.id, 'Approved'), style: FilledButton.styleFrom(backgroundColor: C.green, foregroundColor: Colors.white), child: const Text('Approve')),
                                const SizedBox(width: 8),
                                OutlinedButton(onPressed: () => emp.updateLeaveStatus(l.id, 'Rejected'), style: OutlinedButton.styleFrom(foregroundColor: C.red), child: const Text('Reject')),
                              ]),
                            ]),
                          ),
                        ),
                    ]),
                    ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 28), children: [
                      if (emp.tours.isEmpty) Panel(child: Text('No tour bills submitted yet.', style: TextStyle(color: C.mute))),
                      for (final t in emp.tours)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Panel(
                            radius: 18,
                            padding: const EdgeInsets.all(12),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                if (photoImage(t.proofPhoto) != null) ...[
                                  GestureDetector(
                                    onTap: () => showDialog<void>(context: context, builder: (_) => Dialog(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: Image(image: photoImage(t.proofPhoto)!, fit: BoxFit.contain)))),
                                    child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image(image: photoImage(t.proofPhoto)!, width: 52, height: 52, fit: BoxFit.cover)),
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(t.site, style: const TextStyle(fontWeight: FontWeight.w800)),
                                    Text('${t.date} · ${t.km.toStringAsFixed(0)} km × Rs. ${t.ratePerKm.round()}/km = Rs. ${t.amount.round()}', style: TextStyle(color: C.mute, fontSize: 12)),
                                  ]),
                                ),
                                Tag(t.status, t.status == 'Approved' ? C.green : (t.status == 'Rejected' ? C.red : C.amber)),
                              ]),
                              const SizedBox(height: 8),
                              Row(children: [
                                FilledButton(onPressed: () => emp.updateTourStatus(t.id, 'Approved'), style: FilledButton.styleFrom(backgroundColor: C.green, foregroundColor: Colors.white), child: const Text('Approve')),
                                const SizedBox(width: 8),
                                OutlinedButton(onPressed: () => emp.updateTourStatus(t.id, 'Rejected'), style: OutlinedButton.styleFrom(foregroundColor: C.red), child: const Text('Reject')),
                              ]),
                            ]),
                          ),
                        ),
                    ]),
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
