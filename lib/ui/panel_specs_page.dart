import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/estimator_data.dart';
import 'theme.dart';
import 'widgets.dart';

class PanelMatrixResult {
  final int panelWp;
  final double kw;
  final int panelCount;
  final double areaM2;
  const PanelMatrixResult({required this.panelWp, required this.kw, required this.panelCount, required this.areaM2});
}

/// Full-screen Interactive Panel Specs & Live Bidirectional Capacity Matrix.
/// Interlinks System Size (kW) <-> Panel Count <-> Roof Area (m² / sq ft) without defaulting to 0.
class PanelSpecsPage extends StatefulWidget {
  final int initialWp;
  final double? initialAreaM2;
  const PanelSpecsPage({super.key, this.initialWp = 550, this.initialAreaM2});

  @override
  State<PanelSpecsPage> createState() => _PanelSpecsPageState();
}

class _PanelSpecsPageState extends State<PanelSpecsPage> with SingleTickerProviderStateMixin {
  late final TabController _tc = TabController(length: 2, vsync: this);
  late PanelModel _selected;
  final _kwCtrl = TextEditingController();
  final _panelsCtrl = TextEditingController();
  final _areaCtrl = TextEditingController();
  String? _err;

  static const _areaFactor = 1.38;

  @override
  void initState() {
    super.initState();
    _selected = kPanelModels.firstWhere((p) => p.wp == widget.initialWp, orElse: () => kPanelModels[1]);
    if (widget.initialAreaM2 != null && widget.initialAreaM2! > 0) {
      _areaCtrl.text = widget.initialAreaM2!.toStringAsFixed(1);
      _onAreaChanged(_areaCtrl.text);
    }
  }

  @override
  void dispose() {
    _tc.dispose();
    _kwCtrl.dispose();
    _panelsCtrl.dispose();
    _areaCtrl.dispose();
    super.dispose();
  }

  double get _effAreaPerPanel => _selected.areaM2 * _areaFactor;

  void _onKwChanged(String raw) {
    final e = validateNumText(raw, min: 0.5, max: 300000, allowZero: false);
    if (raw.trim().isEmpty) {
      setState(() {
        _panelsCtrl.text = '';
        _areaCtrl.text = '';
        _err = null;
      });
      return;
    }
    if (e != null) {
      setState(() => _err = 'System Size (kW): $e');
      return;
    }
    final kw = double.parse(raw.trim());
    final count = math.max(1, (kw * 1000 / _selected.wp).ceil());
    final area = count * _effAreaPerPanel;
    setState(() {
      _err = null;
      _panelsCtrl.text = '$count';
      _areaCtrl.text = area.toStringAsFixed(1);
    });
  }

  void _onPanelsChanged(String raw) {
    final e = validateNumText(raw, min: 1, max: 1000000, integer: true, allowZero: false);
    if (raw.trim().isEmpty) {
      setState(() {
        _kwCtrl.text = '';
        _areaCtrl.text = '';
        _err = null;
      });
      return;
    }
    if (e != null) {
      setState(() => _err = 'Panel Count: $e');
      return;
    }
    final count = int.parse(raw.trim());
    final kw = count * _selected.wp / 1000.0;
    final area = count * _effAreaPerPanel;
    setState(() {
      _err = null;
      _kwCtrl.text = kw.toStringAsFixed(2);
      _areaCtrl.text = area.toStringAsFixed(1);
    });
  }

  void _onAreaChanged(String raw) {
    final e = validateNumText(raw, min: 1, max: 5000000, allowZero: false);
    if (raw.trim().isEmpty) {
      setState(() {
        _kwCtrl.text = '';
        _panelsCtrl.text = '';
        _err = null;
      });
      return;
    }
    if (e != null) {
      setState(() => _err = 'Roof Area (m²): $e');
      return;
    }
    final area = double.parse(raw.trim());
    final count = math.max(1, (area / _effAreaPerPanel).floor());
    final kw = count * _selected.wp / 1000.0;
    setState(() {
      _err = null;
      _panelsCtrl.text = '$count';
      _kwCtrl.text = kw.toStringAsFixed(2);
    });
  }

  void _selectModel(PanelModel m) {
    setState(() => _selected = m);
    if (_kwCtrl.text.trim().isNotEmpty) {
      _onKwChanged(_kwCtrl.text);
    } else if (_panelsCtrl.text.trim().isNotEmpty) {
      _onPanelsChanged(_panelsCtrl.text);
    } else if (_areaCtrl.text.trim().isNotEmpty) {
      _onAreaChanged(_areaCtrl.text);
    }
  }

  void _apply() {
    final kw = double.tryParse(_kwCtrl.text.trim()) ?? 0;
    final count = int.tryParse(_panelsCtrl.text.trim()) ?? 0;
    final area = double.tryParse(_areaCtrl.text.trim()) ?? 0;
    if (_err != null) {
      toast(context, _err!);
      return;
    }
    Navigator.pop(
      context,
      PanelMatrixResult(panelWp: _selected.wp, kw: kw, panelCount: count, areaM2: area),
    );
  }

  @override
  Widget build(BuildContext context) {
    final areaVal = double.tryParse(_areaCtrl.text.trim());
    final sqft = areaVal == null ? null : (areaVal * 10.7639);
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('Panel Specs & Capacity Matrix', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: PillTabs(controller: _tc, labels: const ['Capacity Matrix', 'Panel Catalog']),
              ),
              Expanded(
                child: TabBarView(controller: _tc, children: [
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    children: [
                      SectionCard(
                        icon: Icons.solar_power_outlined,
                        iconColor: C.orange,
                        title: 'Active Module: ${_selected.wp} Wp ${_selected.name}',
                        tag: Tag(_selected.dcr ? 'DCR' : 'Non-DCR', _selected.dcr ? C.green : C.sky),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            'Size: ${_selected.lengthMm.round()} × ${_selected.widthMm.round()} mm · Area: ${_selected.areaM2.toStringAsFixed(2)} m² · Eff: ${_selected.efficiency.toStringAsFixed(1)}%',
                            style: TextStyle(color: C.mute, fontSize: 12.5),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final p in kPanelModels)
                                ChoiceChip(
                                  label: Text('${p.wp}W ${p.dcr ? 'DCR' : ''}'),
                                  selected: p.wp == _selected.wp && p.dcr == _selected.dcr,
                                  onSelected: (_) => _selectModel(p),
                                ),
                            ],
                          ),
                        ]),
                      ),
                      SectionCard(
                        icon: Icons.sync_alt,
                        iconColor: C.blue,
                        title: 'Live Bidirectional Calculator',
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Edit any one field to instantly calculate the other two. Leave empty to clear.', style: TextStyle(color: C.mute, fontSize: 12.5)),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _kwCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: _onKwChanged,
                            decoration: plainField().copyWith(labelText: 'System Capacity (kWp)', hintText: 'e.g. 5 or 10'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _panelsCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: _onPanelsChanged,
                            decoration: plainField().copyWith(labelText: 'Number of Solar Panels', hintText: 'e.g. 10'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _areaCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: _onAreaChanged,
                            decoration: plainField().copyWith(
                              labelText: 'Required Roof Area (m²)',
                              hintText: 'e.g. 45',
                              helperText: sqft == null ? null : '≈ ${sqft.round()} sq ft (includes walkways & row pitch)',
                            ),
                          ),
                          if (_err != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(_err!, style: TextStyle(color: C.red, fontWeight: FontWeight.w700, fontSize: 12.5)),
                            ),
                          const SizedBox(height: 14),
                          Text('Quick Capacity Presets', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final preset in const [3, 5, 10, 15, 25, 50, 100])
                                ActionChip(
                                  label: Text('$preset kW'),
                                  onPressed: () {
                                    _kwCtrl.text = '$preset';
                                    _onKwChanged('$preset');
                                  },
                                ),
                            ],
                          ),
                        ]),
                      ),
                      FilledButton.icon(
                        onPressed: _apply,
                        icon: const Icon(Icons.check),
                        label: const Text('Use Selected Panel & Capacity', style: TextStyle(fontWeight: FontWeight.w800)),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          backgroundColor: C.orange,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        ),
                      ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    children: [
                      for (final m in kPanelModels)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Panel(
                            radius: 20,
                            padding: const EdgeInsets.all(14),
                            onTap: () {
                              _selectModel(m);
                              _tc.animateTo(0);
                            },
                            child: Row(children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: (m.dcr ? C.green : C.sky).withValues(alpha: .15),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                alignment: Alignment.center,
                                child: Text('${m.wp}W', style: TextStyle(color: m.dcr ? C.green : C.sky, fontWeight: FontWeight.w800, fontSize: 13)),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${m.wp} Wp ${m.name}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                                  Text('${m.lengthMm.round()} × ${m.widthMm.round()} mm · ${m.areaM2.toStringAsFixed(2)} m² · Eff ${m.efficiency.toStringAsFixed(1)}%', style: TextStyle(color: C.mute, fontSize: 12)),
                                ]),
                              ),
                              Tag(m.dcr ? 'DCR' : 'Non-DCR', m.dcr ? C.green : C.sky),
                            ]),
                          ),
                        ),
                    ],
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
