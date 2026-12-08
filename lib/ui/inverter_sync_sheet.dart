import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/backend_service.dart';
import '../core/fleet.dart';
import '../core/store.dart';
import 'inv_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Inverter connection window.
///
/// Customer: connects the one inverter that belongs to the customer.
/// Employee: adds a plant to the fleet (or edits [plant]); one portal account can bring in all
/// of its plants at once.
///
/// Two ways to connect: Manufacturer website login, or API integration.
Future<void> showInverterSyncDialog(BuildContext context, AppState s, {FleetPlant? plant}) =>
    showDialog<void>(context: context, builder: (_) => _InverterSyncDialog(state: s, plant: plant));

class _InverterSyncDialog extends StatefulWidget {
  final AppState state;
  final FleetPlant? plant;
  const _InverterSyncDialog({required this.state, this.plant});
  @override
  State<_InverterSyncDialog> createState() => _InverterSyncDialogState();
}

class _InverterSyncDialogState extends State<_InverterSyncDialog> {
  late String authMode; // 'website' | 'api'
  late String brand;
  late final TextEditingController label, username, password, apiKey, apiSecret, stationId, loggerSn, inverterSn, customUrl;
  bool obscure = true;
  bool busy = false;
  String statusMsg = '';
  bool statusError = false;
  InverterSnapshot? shown; // newest snapshot for this dialog (spec + generation)
  List<StationRef> stations = const [];
  FleetPlant? current; // employee: the plant being edited / just added

  AppState get s => widget.state;
  bool get isEmp => s.isEmployee;
  String get _pwKey => isEmp ? 'pw_${current?.id ?? ''}' : 'pw_customer';
  String get _secKey => isEmp ? 'sec_${current?.id ?? ''}' : 'sec_customer';

  @override
  void initState() {
    super.initState();
    current = widget.plant;
    final c = isEmp ? (widget.plant?.cfg ?? InverterConfig()) : s.inverterCfg;
    authMode = c.authMode == 'api' ? 'api' : 'website';
    brand = kInverterBrands.any((b) => b.$1 == c.brand) ? c.brand : kInverterBrands.first.$1;
    label = TextEditingController(text: widget.plant?.label ?? '');
    username = TextEditingController(text: c.username);
    password = TextEditingController();
    apiKey = TextEditingController(text: c.apiKey);
    apiSecret = TextEditingController();
    stationId = TextEditingController(text: c.stationId);
    loggerSn = TextEditingController(text: c.loggerSerial);
    inverterSn = TextEditingController(text: c.inverterSerial);
    customUrl = TextEditingController(text: c.customEndpoint);
    shown = isEmp ? widget.plant?.snap : s.inverterSnap;
    stations = shown?.stations ?? const [];
  }

  @override
  void dispose() {
    for (final c in [label, username, password, apiKey, apiSecret, stationId, loggerSn, inverterSn, customUrl]) {
      c.dispose();
    }
    super.dispose();
  }

  (String id, String label, String portalUrl) get _brandMeta =>
      kInverterBrands.firstWhere((b) => b.$1 == brand, orElse: () => kInverterBrands.first);

  InverterConfig _readConfig({String? station}) => InverterConfig(
        authMode: authMode,
        brand: brand,
        username: username.text.trim(),
        apiKey: apiKey.text.trim(),
        stationId: station ?? stationId.text.trim(),
        loggerSerial: loggerSn.text.trim(),
        inverterSerial: inverterSn.text.trim(),
        customEndpoint: customUrl.text.trim(),
      );

  void _say(String m, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      statusMsg = m;
      statusError = error;
    });
  }

  Future<({String pw, String secret})> _secrets() async {
    var pw = password.text;
    var sec = apiSecret.text;
    // editing a saved inverter: an empty box means "keep the saved one"
    if (pw.isEmpty && (isEmp ? current != null : true)) pw = await CredStore.read(_pwKey);
    if (sec.isEmpty && (isEmp ? current != null : true)) sec = await CredStore.read(_secKey);
    return (pw: pw, secret: sec);
  }

  Future<void> _syncNow() async {
    final cfg = _readConfig();
    final sec = await _secrets();
    if (authMode == 'website' && (cfg.username.isEmpty || sec.pw.isEmpty)) {
      _say('Enter your manufacturer website email/username and password.', error: true);
      return;
    }
    if (authMode == 'api' && cfg.customEndpoint.isEmpty && (cfg.apiKey.isEmpty || sec.secret.isEmpty)) {
      _say('Enter the API Key and Secret, or a custom HTTPS JSON API URL.', error: true);
      return;
    }
    setState(() {
      busy = true;
      statusMsg = 'Connecting to ${_brandMeta.$2}...';
      statusError = false;
    });

    final res = await BackendService.syncInverter(rawBaseUrl: s.prefs.backendUrl, config: cfg, password: sec.pw, apiSecret: sec.secret);
    if (!mounted) return;
    if (!(res.ok && res.snapshot != null)) {
      setState(() => busy = false);
      _say(res.error ?? 'Could not sync inverter data.', error: true);
      return;
    }
    final snap = res.snapshot!;
    if (isEmp) {
      final lbl = label.text.trim();
      if (current != null) {
        // editing a saved plant: update it in place
        current!.cfg = cfg;
        current!.snap = snap;
        current!.error = '';
        current!.checkedMs = DateTime.now().millisecondsSinceEpoch;
        if (lbl.isNotEmpty) current!.label = lbl;
        s.saveFleet();
      } else {
        final p = s.addPlant(cfg, snap, label: lbl);
        if (lbl.isNotEmpty && p.label != lbl) p.label = lbl;
        current = p;
        s.saveFleet();
      }
      s.selectPlant(current!.id);
      await CredStore.save('pw_${current!.id}', sec.pw);
      await CredStore.save('sec_${current!.id}', sec.secret);
    } else {
      s.inverterCfg = cfg;
      s.customerSyncError = '';
      s.customerCheckedMs = DateTime.now().millisecondsSinceEpoch;
      s.applyCustomerSnapshot(snap);
      await CredStore.save('pw_customer', sec.pw);
      await CredStore.save('sec_customer', sec.secret);
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      shown = snap;
      stations = snap.stations;
    });
    _say('Connected: ${snap.plantName.isEmpty ? _brandMeta.$2 : snap.plantName} · ${snap.currentKw.toStringAsFixed(2)} kW live. Values refresh automatically.');
  }

  /// Employee: brings in every other plant found on this portal account.
  Future<void> _importAll() async {
    final sec = await _secrets();
    final known = {for (final f in s.fleet) '${f.cfg.brand}|${f.cfg.username}|${f.cfg.apiKey}|${f.cfg.stationId}'};
    final todo = [for (final st in stations) if (!known.contains('$brand|${username.text.trim()}|${apiKey.text.trim()}|${st.id}')) st];
    if (todo.isEmpty) {
      _say('All plants on this account are already added.');
      return;
    }
    setState(() => busy = true);
    var added = 0;
    for (var i = 0; i < todo.length; i++) {
      _say('Adding plant ${i + 1} of ${todo.length}: ${todo[i].name}...');
      final cfg = _readConfig(station: todo[i].id);
      final res = await BackendService.syncInverter(rawBaseUrl: s.prefs.backendUrl, config: cfg, password: sec.pw, apiSecret: sec.secret);
      if (!mounted) return;
      if (res.ok && res.snapshot != null) {
        final p = s.addPlant(cfg, res.snapshot!, label: todo[i].name);
        await CredStore.save('pw_${p.id}', sec.pw);
        await CredStore.save('sec_${p.id}', sec.secret);
        added++;
      }
    }
    if (!mounted) return;
    setState(() => busy = false);
    _say('Added $added of ${todo.length} plants. Open the Inverter tab to see them all.', error: added == 0);
  }

  Widget _modeChip(String id, IconData icon, String title, String sub) {
    final on = authMode == id;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          authMode = id;
          statusMsg = '';
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: on ? C.orange : C.card2,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: on ? C.orange : C.line),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 20, color: on ? Colors.white : C.sky),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(title, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: on ? Colors.white : C.text)),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(sub, maxLines: 1, style: TextStyle(fontSize: 11, color: on ? Colors.white.withValues(alpha: .9) : C.mute)),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _eye() => IconButton(
        onPressed: () => setState(() => obscure = !obscure),
        icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 19),
      );

  Future<void> _confirmRemove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isEmp ? 'Remove this plant?' : 'Disconnect inverter?'),
        content: Text(isEmp ? 'It will no longer appear in the Inverter tab or in alerts.' : 'Your inverter values on Home will show NA again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(isEmp ? 'Remove' : 'Disconnect', style: TextStyle(color: C.red))),
        ],
      ),
    );
    if (ok != true) return;
    if (isEmp && current != null) {
      await s.removePlant(current!.id);
    } else if (!isEmp) {
      s.clearInverter();
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final snap = shown;
    final connected = isEmp ? current != null : s.inverterSnap != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: h * .92),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: C.chipSun, shape: BoxShape.circle),
                child: Icon(Icons.electric_bolt, color: C.orange),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(isEmp ? (widget.plant == null ? 'Add inverter plant' : 'Inverter connection') : 'Inverter Live Sync',
                      style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.w800)),
                  Text('Manufacturer Website Login or API Integration', style: TextStyle(color: C.mute, fontSize: 12.5)),
                ]),
              ),
              Material(
                color: C.chip,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(context),
                  child: const SizedBox(width: 40, height: 40, child: Icon(Icons.close, size: 20)),
                ),
              ),
            ]),
          ),
          Divider(color: C.line, height: 1),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              children: [
                Row(children: [
                  _modeChip('website', Icons.login, 'Manufacturer Login', 'Portal credentials'),
                  const SizedBox(width: 10),
                  _modeChip('api', Icons.api, 'API Integration', 'Key / JSON endpoint'),
                ]),
                const SizedBox(height: 14),
                if (isEmp)
                  SectionCard(
                    icon: Icons.label_outline,
                    title: 'Plant name',
                    child: TextField(controller: label, decoration: plainField().copyWith(hintText: 'For example: Sharma Residence 5 kW')),
                  ),
                SectionCard(
                  icon: Icons.solar_power_outlined,
                  title: 'Inverter Manufacturer',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    DropdownButtonFormField<String>(
                      key: ValueKey('inv_brand_$brand'),
                      initialValue: brand,
                      isExpanded: true,
                      decoration: plainField(),
                      items: [for (final b in kInverterBrands) DropdownMenuItem(value: b.$1, child: Text(b.$2))],
                      onChanged: (v) => setState(() => brand = v ?? brand),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => launchUrl(Uri.parse(_brandMeta.$3), mode: LaunchMode.externalApplication),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text('Open ${_brandMeta.$2} Website'),
                      ),
                    ),
                  ]),
                ),
                if (authMode == 'website')
                  SectionCard(
                    icon: Icons.lock_outline,
                    title: 'Manufacturer Website Credentials',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const FieldLabel('Email / Username'),
                      TextField(controller: username, keyboardType: TextInputType.emailAddress, decoration: plainField()),
                      FieldLabel(connected ? 'Password (leave empty to keep the saved one)' : 'Password'),
                      TextField(controller: password, obscureText: obscure, decoration: plainField(suffix: _eye())),
                      const FieldLabel('Plant / Station ID (Optional)'),
                      TextField(controller: stationId, decoration: plainField()),
                      const FieldLabel('Inverter serial no. (Optional)'),
                      TextField(controller: inverterSn, decoration: plainField()),
                      const FieldLabel('Data logger serial no. (Optional)'),
                      TextField(controller: loggerSn, decoration: plainField()),
                      const SizedBox(height: 8),
                      Text('The password is kept in the phone\'s encrypted storage so the values can refresh by themselves.', style: TextStyle(color: C.mute, fontSize: 11.5)),
                    ]),
                  )
                else
                  SectionCard(
                    icon: Icons.vpn_key_outlined,
                    title: 'API Integration Credentials',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const FieldLabel('API Key / Key ID / Bearer Token'),
                      TextField(controller: apiKey, decoration: plainField()),
                      FieldLabel(connected ? 'API Key Secret (leave empty to keep the saved one)' : 'API Key Secret'),
                      TextField(controller: apiSecret, obscureText: obscure, decoration: plainField(suffix: _eye())),
                      const FieldLabel('Station / Plant ID (Optional)'),
                      TextField(controller: stationId, decoration: plainField()),
                      const FieldLabel('Custom HTTPS JSON API Endpoint (Optional)'),
                      TextField(controller: customUrl, keyboardType: TextInputType.url, decoration: plainField()),
                    ]),
                  ),
                if (statusMsg.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (statusError ? C.red : C.green).withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: (statusError ? C.red : C.green).withValues(alpha: .45)),
                    ),
                    child: Text(statusMsg, style: TextStyle(color: statusError ? C.red : C.green, fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                // one portal account, several plants
                if (stations.length > 1 && isEmp)
                  SectionCard(
                    icon: Icons.apartment_outlined,
                    title: '${stations.length} plants on this account',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final st in stations.take(8))
                        Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('• ${st.name.isEmpty ? st.id : st.name}', style: TextStyle(color: C.mute, fontSize: 12.5))),
                      if (stations.length > 8) Text('and ${stations.length - 8} more', style: TextStyle(color: C.mute, fontSize: 12.5)),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: busy ? null : _importAll,
                        icon: const Icon(Icons.playlist_add, size: 20),
                        label: const Text('Import all plants from this account'),
                      ),
                    ]),
                  ),
                if (stations.length > 1 && !isEmp)
                  SectionCard(
                    icon: Icons.apartment_outlined,
                    title: 'Choose your plant',
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('plant_${stationId.text}'),
                      initialValue: stations.any((x) => x.id == stationId.text.trim()) ? stationId.text.trim() : null,
                      isExpanded: true,
                      hint: const Text('Select plant'),
                      decoration: plainField(),
                      items: [for (final st in stations) DropdownMenuItem(value: st.id, child: Text(st.name.isEmpty ? st.id : st.name, overflow: TextOverflow.ellipsis))],
                      onChanged: busy
                          ? null
                          : (v) {
                              if (v == null) return;
                              stationId.text = v;
                              _syncNow();
                            },
                    ),
                  ),
                if (snap != null) ...[
                  InverterSpecCard(snap: snap),
                  PlantGenerationCard(snap: snap),
                ],
                if (connected)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _confirmRemove,
                      icon: Icon(Icons.link_off, size: 18, color: C.red),
                      label: Text(isEmp ? 'Remove this plant' : 'Disconnect inverter', style: TextStyle(color: C.red)),
                    ),
                  ),
              ],
            ),
          ),
          Divider(color: C.line, height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Row(children: [
              Expanded(
                flex: 4,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    backgroundColor: C.chip,
                    foregroundColor: C.text,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                  child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 6,
                child: FilledButton.icon(
                  onPressed: busy ? null : _syncNow,
                  icon: busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                      : const Icon(Icons.sync, size: 20),
                  label: Text(busy ? 'Syncing...' : (connected ? 'Save & Sync Now' : 'Login & Sync Now'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: C.orange,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
