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
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _InverterSyncDialog(state: s, plant: plant),
      ),
    );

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
    if (res.requiresPlantSelection && res.discoveredPlants.isNotEmpty) {
      setState(() {
        busy = false;
        stations = res.discoveredPlants;
      });
      _say(
        isEmp
            ? 'Connected! Found ${stations.length} plants on this inverter account. Tap "Import All ${stations.length} Plants" or pick any plant below.'
            : 'Connected! Found ${stations.length} plants on this inverter account. Tap any plant below to sync & view.',
      );
      return;
    }
    if (!(res.ok && res.snapshot != null)) {
      setState(() {
        busy = false;
        if (res.discoveredPlants.isNotEmpty) stations = res.discoveredPlants;
      });
      _say(res.error ?? 'Could not sync inverter data.', error: true);
      return;
    }
    final rawSnap = res.snapshot!;
    final mergedStations = res.discoveredPlants.isNotEmpty
        ? res.discoveredPlants
        : (rawSnap.stations.isNotEmpty ? rawSnap.stations : stations);
    final snap = InverterSnapshot(
      brand: rawSnap.brand,
      authMode: rawSnap.authMode,
      plantName: rawSnap.plantName,
      plantStatus: rawSnap.plantStatus,
      loggerStatus: rawSnap.loggerStatus,
      currentKw: rawSnap.currentKw,
      todayKwh: rawSnap.todayKwh,
      monthKwh: rawSnap.monthKwh,
      totalKwh: rawSnap.totalKwh,
      ratedKw: rawSnap.ratedKw,
      gridVoltageV: rawSnap.gridVoltageV,
      inverterTempC: rawSnap.inverterTempC,
      batterySocPct: rawSnap.batterySocPct,
      dailyLogs: rawSnap.dailyLogs,
      syncedAt: rawSnap.syncedAt,
      note: rawSnap.note,
      model: rawSnap.model,
      serial: rawSnap.serial,
      specs: rawSnap.specs,
      stations: mergedStations,
    );
    if (isEmp) {
      final lbl = label.text.trim();
      final effectiveCfg = (cfg.stationId.isEmpty && mergedStations.isNotEmpty)
          ? _readConfig(station: mergedStations.first.id)
          : cfg;
      if (current != null) {
        current!.cfg = effectiveCfg;
        current!.snap = snap;
        current!.error = '';
        current!.checkedMs = DateTime.now().millisecondsSinceEpoch;
        if (lbl.isNotEmpty) current!.label = lbl;
        s.saveFleet();
      } else {
        final p = s.addPlant(effectiveCfg, snap, label: lbl.isNotEmpty ? lbl : snap.plantName);
        if (lbl.isNotEmpty && p.label != lbl) p.label = lbl;
        current = p;
        s.saveFleet();
      }
      s.selectPlant(current!.id);
      await CredStore.save('pw_${current!.id}', sec.pw);
      await CredStore.save('sec_${current!.id}', sec.secret);
      await s.saveEmployeePlantToServer(current!, password: sec.pw, apiSecret: sec.secret);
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
      stations = mergedStations;
    });
    final extraNote = mergedStations.length > 1
        ? ' Found ${mergedStations.length} connected plants — ${isEmp ? 'tap "Import All ${mergedStations.length} Plants" below!' : 'all ${mergedStations.length} plants listed below.'}'
        : ' Values refresh automatically.';
    _say('Connected: ${snap.plantName.isEmpty ? _brandMeta.$2 : snap.plantName} · ${snap.currentKw.toStringAsFixed(2)} kW live.$extraNote');
  }

  /// Brings in EVERY plant discovered on this inverter account into the fleet at once.
  Future<void> _importAll() async {
    final sec = await _secrets();
    if (stations.isEmpty) return;
    final known = {for (final f in s.fleet) '${f.cfg.brand}|${f.cfg.username}|${f.cfg.apiKey}|${f.cfg.stationId}'};
    final todo = [for (final st in stations) if (!known.contains('$brand|${username.text.trim()}|${apiKey.text.trim()}|${st.id}')) st];
    if (todo.isEmpty) {
      _say('All ${stations.length} plants on this account are already connected.');
      return;
    }
    setState(() => busy = true);
    var added = 0;
    for (var i = 0; i < todo.length; i++) {
      final st = todo[i];
      _say('Importing plant ${i + 1} of ${todo.length}: ${st.name.isEmpty ? st.id : st.name}...');
      final cfg = InverterConfig(
        authMode: authMode,
        brand: brand,
        username: username.text.trim(),
        apiKey: apiKey.text.trim(),
        stationId: st.id,
        loggerSerial: st.loggerSerial.isNotEmpty ? st.loggerSerial : loggerSn.text.trim(),
        inverterSerial: st.inverterSerial.isNotEmpty ? st.inverterSerial : inverterSn.text.trim(),
        customEndpoint: customUrl.text.trim(),
      );
      final res = await BackendService.syncInverter(rawBaseUrl: s.prefs.backendUrl, config: cfg, password: sec.pw, apiSecret: sec.secret);
      if (!mounted) return;
      InverterSnapshot? snap = res.ok ? res.snapshot : null;
      // Fallback to discovered live telemetry if portal throttled secondary per-plant detail request
      snap ??= InverterSnapshot(
        brand: brand,
        authMode: authMode,
        plantName: st.name.isEmpty ? 'Plant ${st.id}' : st.name,
        plantStatus: st.status.isNotEmpty ? st.status : ((st.liveKw ?? 0) > 0 ? 'online' : 'standby'),
        loggerStatus: (st.liveKw ?? 0) > 0 ? 'online' : 'standby',
        currentKw: st.liveKw ?? 0,
        todayKwh: st.todayKwh ?? 0,
        monthKwh: 0,
        totalKwh: st.totalKwh ?? 0,
        ratedKw: st.capacityKwp ?? 0,
        dailyLogs: const [],
        syncedAt: DateTime.now().millisecondsSinceEpoch,
        note: '${_brandMeta.$2} · ${st.id}',
        serial: st.inverterSerial,
        stations: stations,
      );
      final p = s.addPlant(cfg, snap, label: st.name.isEmpty ? snap.plantName : st.name);
      await CredStore.save('pw_${p.id}', sec.pw);
      await CredStore.save('sec_${p.id}', sec.secret);
      await s.saveEmployeePlantToServer(p, password: sec.pw, apiSecret: sec.secret);
      current ??= p;
      shown ??= snap;
      added++;
    }
    if (!mounted) return;
    setState(() => busy = false);
    _say('Imported all $added connected plant${added == 1 ? '' : 's'}! Open the Inverter tab to monitor every plant live.');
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
    final snap = shown;
    final connected = isEmp ? current != null : s.inverterSnap != null;
    return Scaffold(
      backgroundColor: C.bg,
      body: SafeArea(
        child: Column(children: [
          Container(
            color: C.card,
            padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
            child: Row(children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back',
              ),
              const SizedBox(width: 4),
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: C.chipSun, shape: BoxShape.circle),
                child: Icon(Icons.electric_bolt, color: C.orange),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(isEmp ? (widget.plant == null ? 'Add inverter plant' : 'Inverter connection') : 'Inverter Live Sync',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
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
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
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
                // All connected plants discovered on this inverter account (works for BOTH Employee & Customer!)
                if (stations.length > 1)
                  SectionCard(
                    icon: Icons.solar_power_rounded,
                    iconColor: C.orange,
                    title: 'All Connected Plants (${stations.length})',
                    tag: Tag('${stations.length} FOUND', C.green),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (isEmp) ...[
                        FilledButton.icon(
                          onPressed: busy ? null : _importAll,
                          style: FilledButton.styleFrom(
                            backgroundColor: C.green,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(44),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: const Icon(Icons.playlist_add_check_rounded, size: 20),
                          label: Text('Import All ${stations.length} Connected Plants', style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(height: 10),
                      ],
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 240),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: stations.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final st = stations[idx];
                            final active = stationId.text.trim() == st.id ||
                                (shown != null && shown!.plantName.isNotEmpty && shown!.plantName == st.name);
                            final stCol = st.status.toLowerCase() == 'online' || (st.liveKw ?? 0) > 0
                                ? C.green
                                : (st.status.toLowerCase() == 'fault' ? C.red : C.mute);
                            final metrics = <String>[
                              if (st.capacityKwp != null && st.capacityKwp! > 0) '${st.capacityKwp!.toStringAsFixed(1)} kWp',
                              if (st.liveKw != null) '${st.liveKw!.toStringAsFixed(2)} kW live',
                              if (st.todayKwh != null) '${st.todayKwh!.toStringAsFixed(1)} kWh today',
                            ].join(' · ');
                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: busy
                                  ? null
                                  : () {
                                      stationId.text = st.id;
                                      if (st.inverterSerial.isNotEmpty) inverterSn.text = st.inverterSerial;
                                      if (st.loggerSerial.isNotEmpty) loggerSn.text = st.loggerSerial;
                                      _syncNow();
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: active ? C.orange.withValues(alpha: .12) : C.card2,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: active ? C.orange : C.line),
                                ),
                                child: Row(children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(color: stCol, shape: BoxShape.circle),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text(
                                        st.name.isEmpty ? 'Plant ${st.id}' : st.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                      ),
                                      Text(
                                        metrics.isNotEmpty ? metrics : 'Station ID: ${st.id}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: C.mute, fontSize: 11.5),
                                      ),
                                    ]),
                                  ),
                                  Icon(active ? Icons.check_circle_rounded : Icons.chevron_right_rounded, size: 18, color: active ? C.orange : C.mute),
                                ]),
                              ),
                            );
                          },
                        ),
                      ),
                    ]),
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
            ),
          ),
          Divider(color: C.line, height: 1),
          Container(
            color: C.card,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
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
            ),
          ),
        ]),
      ),
    );
  }
}
