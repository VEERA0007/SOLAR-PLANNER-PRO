import 'package:flutter/material.dart';
import '../core/roof_solar.dart';
import 'theme.dart';
import 'widgets.dart';

/// Full-screen 6-parameter Engineering Roof Layout Settings page.
/// Controls panel gap, roof setback, inter-row spacing, fabrication edge clearance,
/// service walkway width & frequency, and obstacle keep-out clearance.
class EngineeringLayoutSettingsPage extends StatefulWidget {
  final EngineeringLayoutConfig initial;
  const EngineeringLayoutSettingsPage({super.key, required this.initial});

  @override
  State<EngineeringLayoutSettingsPage> createState() => _EngineeringLayoutSettingsPageState();
}

class _EngineeringLayoutSettingsPageState extends State<EngineeringLayoutSettingsPage> {
  late final TextEditingController panelGap;
  late final TextEditingController setback;
  late final TextEditingController interRow;
  late final TextEditingController fabClear;
  late final TextEditingController walkwayW;
  late final TextEditingController walkwayEvery;
  late final TextEditingController obsClear;
  bool autoInterRow = true;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    autoInterRow = c.interRowGapMm == null;
    String f(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(0);
    panelGap = TextEditingController(text: f(c.panelGapMm));
    setback = TextEditingController(text: f(c.setbackMm));
    interRow = TextEditingController(text: c.interRowGapMm == null ? '' : f(c.interRowGapMm!));
    fabClear = TextEditingController(text: f(c.fabricationClearanceMm));
    walkwayW = TextEditingController(text: f(c.walkwayWidthMm));
    walkwayEvery = TextEditingController(text: c.walkwayEveryNRows > 0 ? '${c.walkwayEveryNRows}' : '');
    obsClear = TextEditingController(text: f(c.obstacleClearanceMm));
  }

  @override
  void dispose() {
    for (final x in [panelGap, setback, interRow, fabClear, walkwayW, walkwayEvery, obsClear]) {
      x.dispose();
    }
    super.dispose();
  }

  void _applyPreset(String kind) {
    setState(() {
      if (kind == 'rcc') {
        autoInterRow = true;
        panelGap.text = '25';
        setback.text = '500';
        interRow.text = '';
        fabClear.text = '150';
        walkwayW.text = '600';
        walkwayEvery.text = '2';
        obsClear.text = '400';
      } else if (kind == 'commercial') {
        autoInterRow = false;
        panelGap.text = '20';
        setback.text = '800';
        interRow.text = '900';
        fabClear.text = '250';
        walkwayW.text = '800';
        walkwayEvery.text = '3';
        obsClear.text = '600';
      } else if (kind == 'tin') {
        autoInterRow = false;
        panelGap.text = '20';
        setback.text = '400';
        interRow.text = '250';
        fabClear.text = '100';
        walkwayW.text = '500';
        walkwayEvery.text = '4';
        obsClear.text = '300';
      }
    });
  }

  String? get _gapErr => validateNumText(panelGap.text, min: 0, max: 300, allowZero: true, required: true);
  String? get _setbackErr => validateNumText(setback.text, min: 0, max: 3000, allowZero: true, required: true);
  String? get _interRowErr => autoInterRow ? null : validateNumText(interRow.text, min: 100, max: 6000, allowZero: false, required: true);
  String? get _fabErr => validateNumText(fabClear.text, min: 0, max: 1500, allowZero: true, required: true);
  String? get _walkWErr => validateNumText(walkwayW.text, min: 0, max: 2000, allowZero: true);
  String? get _walkNErr => validateNumText(walkwayEvery.text, min: 0, max: 20, integer: true, allowZero: true);
  String? get _obsErr => validateNumText(obsClear.text, min: 0, max: 3000, allowZero: true, required: true);

  void _save() {
    final errs = [_gapErr, _setbackErr, _interRowErr, _fabErr, _walkWErr, _walkNErr, _obsErr];
    if (errs.any((e) => e != null)) {
      setState(() {});
      toast(context, 'Fix highlighted spacing values before applying.');
      return;
    }
    double p(TextEditingController c, double def) => c.text.trim().isEmpty ? def : double.parse(c.text.trim());
    final cfg = EngineeringLayoutConfig(
      panelGapMm: p(panelGap, 25),
      setbackMm: p(setback, 500),
      interRowGapMm: autoInterRow ? null : p(interRow, 600),
      fabricationClearanceMm: p(fabClear, 0),
      walkwayWidthMm: p(walkwayW, 0),
      walkwayEveryNRows: walkwayEvery.text.trim().isEmpty ? 0 : int.parse(walkwayEvery.text.trim()),
      obstacleClearanceMm: p(obsClear, 400),
    );
    Navigator.pop(context, cfg);
  }

  Widget _numField(String label, String hint, TextEditingController c, String? err, {String unit = 'mm', bool enabled = true}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        enabled: enabled,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (_) => setState(() {}),
        decoration: plainField(
          error: err,
          suffix: Padding(
            padding: const EdgeInsets.only(right: 12, top: 14),
            child: Text(unit, style: TextStyle(color: C.mute, fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ).copyWith(labelText: label, hintText: hint),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalEdgeMm = (double.tryParse(setback.text.trim()) ?? 0) + (double.tryParse(fabClear.text.trim()) ?? 0);
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('Engineering Layout Settings', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
              children: [
                Text(
                  'Configure all 6 structural clearances and O&M walkways used during rooftop array generation and DXF export.',
                  style: TextStyle(color: C.mute, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(avatar: Icon(Icons.home_outlined, size: 16, color: C.orange), label: const Text('Residential RCC'), onPressed: () => _applyPreset('rcc')),
                    ActionChip(avatar: Icon(Icons.business_outlined, size: 16, color: C.blue), label: const Text('Commercial Flat'), onPressed: () => _applyPreset('commercial')),
                    ActionChip(avatar: Icon(Icons.warehouse_outlined, size: 16, color: C.green), label: const Text('Industrial Tin Shed'), onPressed: () => _applyPreset('tin')),
                  ],
                ),
                const SizedBox(height: 16),
                SectionCard(
                  icon: Icons.straighten,
                  iconColor: C.orange,
                  title: 'Module & Perimeter Clearances',
                  child: Column(children: [
                    _numField('1. Module-to-Module Clamp Gap', 'e.g. 25', panelGap, _gapErr),
                    _numField('2. Roof Edge Parapet Setback', 'e.g. 500', setback, _setbackErr),
                    _numField('3. Fabrication & Wind Edge Clearance', 'e.g. 150', fabClear, _fabErr),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
                      child: Text(
                        'Effective perimeter keep-out: ${totalEdgeMm.round()} mm (${(totalEdgeMm / 1000).toStringAsFixed(2)} m)',
                        style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                    ),
                  ]),
                ),
                SectionCard(
                  icon: Icons.view_week_outlined,
                  iconColor: C.blue,
                  title: 'Row Pitch & Service Walkways',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto shadow-free inter-row pitch', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      subtitle: Text('Uses Dec 21 9:00–15:00 solar geometry for site latitude', style: TextStyle(color: C.mute, fontSize: 12)),
                      value: autoInterRow,
                      onChanged: (v) => setState(() => autoInterRow = v),
                    ),
                    if (!autoInterRow) _numField('4. Manual Inter-Row Gap', 'e.g. 850', interRow, _interRowErr),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: _numField('5. Walkway Width', 'e.g. 600', walkwayW, _walkWErr)),
                      const SizedBox(width: 10),
                      Expanded(child: _numField('Walkway Every N Rows', '0 = off', walkwayEvery, _walkNErr, unit: 'rows')),
                    ]),
                    _numField('6. Obstacle Safety Clearance', 'e.g. 400', obsClear, _obsErr),
                  ]),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Apply Engineering Layout', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: C.orange,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
