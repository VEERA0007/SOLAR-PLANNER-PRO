import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/quotation.dart';
import '../core/store.dart';
import 'quotation_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

const _panelChoices = [440, 500, 540, 550, 575, 600];

List<double>? monthlyYieldFor(AppState s) =>
    s.monthly == null ? null : [for (final v in s.monthly!.psh) double.parse((v * s.pr).toStringAsFixed(3))];

/// Give a Quotation: the full form (customer, system, pricing, usage) with a live preview.
/// Creates the same PDF / Word as the Quick Estimator and the Estimator tab.
class QuotationPage extends StatefulWidget {
  final AppState state;
  final Lead? lead;
  final QuotationInput? initial;
  const QuotationPage({super.key, required this.state, this.lead, this.initial});
  @override
  State<QuotationPage> createState() => _QuotationPageState();
}

class _QuotationPageState extends State<QuotationPage> {
  late final TextEditingController name, mobile, place, usc, title, kw, rate, gst, units, tariff, yieldC;
  String standard = 'DCR', system = 'On-Grid', phase = '1-Phase', category = 'Residential';
  int panelWp = 540;
  bool subsidy = true;
  bool rateAuto = true, phaseAuto = true;

  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    final l = widget.lead;
    String t(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : trimNum(v.toDouble());
    name = TextEditingController(text: i?.customerName ?? l?.name ?? '');
    mobile = TextEditingController(text: i?.customerMobile ?? l?.mobile ?? '');
    place = TextEditingController(text: i?.sitePlace ?? l?.address ?? '');
    usc = TextEditingController(text: i?.usc ?? '');
    title = TextEditingController(text: i?.plantTitle ?? '');
    final startKw = i != null ? i.capacityKwp : ((l?.kwp ?? 0) > 0 ? l!.kwp : 5.0);
    kw = TextEditingController(text: t(startKw));
    if (i != null) {
      standard = i.moduleStandard;
      system = i.systemType;
      phase = i.phaseType;
      category = i.consumerCategory;
      panelWp = _panelChoices.contains(i.panelWp) ? i.panelWp : 540;
      subsidy = i.subsidy;
      rateAuto = false;
      phaseAuto = false;
    }
    rate = TextEditingController(text: t(i?.ratePerKw ?? defaultRatePerKw(startKw, standard, system)));
    gst = TextEditingController(text: t(i?.gstPercent ?? 8.9));
    units = TextEditingController(text: (i != null && i.monthlyUnits > 0) ? t(i.monthlyUnits) : '');
    tariff = TextEditingController(text: t(i?.tariff ?? double.parse(s.site.tariff.toStringAsFixed(2))));
    yieldC = TextEditingController(text: t(i?.yieldPerKwDay ?? double.parse(s.locationYield.toStringAsFixed(2))));
    if (i == null) _autoPhase(startKw);
  }

  @override
  void dispose() {
    for (final c in [name, mobile, place, usc, title, kw, rate, gst, units, tariff, yieldC]) {
      c.dispose();
    }
    super.dispose();
  }

  double _d(TextEditingController c, double def) => double.tryParse(c.text.trim()) ?? def;

  void _autoPhase(double k) {
    if (phaseAuto) phase = k > 5 ? '3-Phase' : '1-Phase';
  }

  void _afterSizeChange() {
    final k = _d(kw, 0);
    _autoPhase(k);
    if (rateAuto && k > 0) rate.text = defaultRatePerKw(k, standard, system).round().toString();
    setState(() {});
  }

  QuotationInput _input() {
    final k = math.max(0.5, _d(kw, 0));
    final panels = math.max(1, (k * 1000 / panelWp).ceil());
    final q = QuotationInput(
      plantTitle: title.text.trim(),
      customerName: name.text.trim(),
      customerMobile: mobile.text.trim(),
      sitePlace: place.text.trim(),
      usc: usc.text.trim(),
      consumerCategory: category,
      moduleStandard: standard,
      systemType: system,
      phaseType: phase,
      panelWp: panelWp,
      panelCount: panels,
      ratePerKw: math.max(1, _d(rate, 55000)),
      gstPercent: _d(gst, 8.9).clamp(0, 28).toDouble(),
      subsidy: subsidy,
      monthlyUnits: math.max(0, _d(units, 0)),
      tariff: math.max(0.1, _d(tariff, 7.5)),
      yieldPerKwDay: _d(yieldC, 4).clamp(1, 7).toDouble(),
      monthlyYield: monthlyYieldFor(s),
    );
    return q;
  }

  Widget _num(String label, TextEditingController c, {String? hint, VoidCallback? onChanged, bool decimal = true, double? min, double? max, bool allowZero = true, bool required = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FieldLabel(label),
        TextField(
          controller: c,
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          decoration: plainField(error: validateNumText(c.text, min: min, max: max, integer: !decimal, allowZero: allowZero, required: required)).copyWith(hintText: hint),
          onChanged: (_) => onChanged != null ? onChanged() : setState(() {}),
        ),
      ]);

  Widget _drop(String label, String value, List<String> items, ValueChanged<String> on) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FieldLabel(label),
        DropdownButtonFormField<String>(
          key: ValueKey('$label$value'),
          initialValue: value,
          isExpanded: true,
          decoration: plainField(),
          items: [for (final x in items) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis))],
          onChanged: (v) {
            if (v != null) on(v);
          },
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final q = _input();
    final quote = Quotation.build(q);
    return Scaffold(
      appBar: AppBar(title: const Text('Give a Quotation', style: TextStyle(fontWeight: FontWeight.w800))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListenableBuilder(
              listenable: s.emp,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                children: [
                  SectionCard(
                    icon: Icons.person_outline,
                    title: 'Customer and site',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const FieldLabel('Customer name'),
                      TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: plainField()),
                      const FieldLabel('Mobile number'),
                      TextField(
                        controller: mobile,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(14)],
                        decoration: plainField(),
                      ),
                      const FieldLabel('Site place'),
                      TextField(controller: place, textCapitalization: TextCapitalization.words, decoration: plainField().copyWith(hintText: 'Area, city')),
                      const FieldLabel('USC number (optional)'),
                      TextField(controller: usc, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 -]'))], decoration: plainField()),
                      const FieldLabel('Plant title (leave empty for automatic)'),
                      TextField(controller: title, decoration: plainField().copyWith(hintText: defaultPlantTitle(quote.capacityKwp, standard, system))),
                    ]),
                  ),
                  SectionCard(
                    icon: Icons.solar_power_outlined,
                    title: 'System',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: _num('System size (kW)', kw, hint: 'e.g. 3', min: 0.5, max: 5000, allowZero: false, onChanged: _afterSizeChange)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _drop('Panel (Wp)', '$panelWp', [for (final p in _panelChoices) '$p'], (v) {
                            panelWp = int.parse(v);
                            setState(() {});
                          }),
                        ),
                      ]),
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('${q.panelCount} panels x $panelWp Wp = ${quote.capacityKwp.toStringAsFixed(2)} kWp', style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: _drop('Module', standard, const ['DCR', 'Non-DCR'], (v) {
                            standard = v;
                            _afterSizeChange();
                          }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _drop('System type', system, const ['On-Grid', 'Hybrid', 'Off-Grid'], (v) {
                            system = v;
                            _afterSizeChange();
                          }),
                        ),
                      ]),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: _drop('Phase', phase, const ['1-Phase', '3-Phase'], (v) {
                            phaseAuto = false;
                            phase = v;
                            setState(() {});
                          }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _drop('Category', category, const ['Residential', 'Commercial', 'Industrial', 'Agricultural'], (v) {
                            category = v;
                            final u = math.max(100.0, _d(units, 300));
                            final key = v.toLowerCase() == 'residential' ? 'domestic' : v.toLowerCase();
                            tariff.text = s.st.cat(key).marginal(u).toStringAsFixed(2);
                            subsidy = v == 'Residential' && standard == 'DCR';
                            setState(() {});
                          }),
                        ),
                      ]),
                    ]),
                  ),
                  SectionCard(
                    icon: Icons.currency_rupee,
                    title: 'Pricing',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: _num('Rate per kW (before GST)', rate, hint: 'Enter rate', min: 1, max: 1000000, allowZero: false, onChanged: () {
                            rateAuto = false;
                            setState(() {});
                          }),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: _num('GST %', gst, hint: '0 - 28', min: 0, max: 28, allowZero: true)),
                      ]),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: subsidy,
                        onChanged: (v) => setState(() => subsidy = v),
                        title: const Text('PM Surya Ghar subsidy', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text('Only for residential DCR systems', style: TextStyle(color: C.mute, fontSize: 12)),
                      ),
                    ]),
                  ),
                  SectionCard(
                    icon: Icons.bolt_outlined,
                    title: 'Usage and sun',
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: _num('Units per month', units, min: 1, allowZero: false)),
                      const SizedBox(width: 8),
                      Expanded(child: _num('Tariff (Rs./unit)', tariff, min: 0.5, max: 50, allowZero: false)),
                      const SizedBox(width: 8),
                      Expanded(child: _num('kWh per kW/day', yieldC, min: 1, max: 7, allowZero: false)),
                    ]),
                  ),
                  Panel(
                    radius: 22,
                    border: C.orange,
                    padding: const EdgeInsets.all(14),
                    child: Column(children: [
                      _line('Gross cost (incl. GST)', inr(quote.grossCost)),
                      _line('Subsidy', quote.subsidy > 0 ? '- ${inr(quote.subsidy)}' : 'Not applicable'),
                      _line('Net payable', inr(quote.netPayable), strong: true),
                      _line('Generation per year', '${groupIndian(quote.annualGen)} kWh'),
                      _line('First-year saving', inr(quote.annualSavings)),
                      _line('Payback', quote.payback == null ? '-' : '${fmt1(quote.payback!)} years'),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () {
                      if (name.text.trim().isEmpty || place.text.trim().isEmpty) {
                        toast(context, 'Enter the customer name and site place first');
                        return;
                      }
                      final numErr = validateNumText(kw.text, min: 0.5, max: 5000, allowZero: false, required: true) ??
                          validateNumText(rate.text, min: 1, max: 1000000, allowZero: false, required: true) ??
                          validateNumText(gst.text, min: 0, max: 28, allowZero: true) ??
                          validateNumText(units.text, min: 1, allowZero: false) ??
                          validateNumText(tariff.text, min: 0.5, max: 50, allowZero: false) ??
                          validateNumText(yieldC.text, min: 1, max: 7, allowZero: false);
                      if (numErr != null) {
                        toast(context, 'Fix highlighted numeric field: $numErr');
                        return;
                      }
                      showQuotationSheet(context, s, q);
                    },
                    icon: const Icon(Icons.description_outlined),
                    label: const Text('Create quotation (PDF / Word)', style: TextStyle(fontWeight: FontWeight.w800)),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  ),
                  const SizedBox(height: 18),
                  Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 8), child: Text('Saved quotations', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5))),
                  if (s.emp.quotes.isEmpty) Panel(child: Text('Quotations you create are listed here so you can download them again.', style: TextStyle(color: C.mute))),
                  for (final r in s.emp.quotes) _SavedQuote(state: s, rec: r),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(String k, String v, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(k, style: TextStyle(color: C.mute, fontWeight: FontWeight.w600, fontSize: 13))),
          Text(v, style: TextStyle(fontWeight: FontWeight.w800, fontSize: strong ? 16 : 13.5, color: strong ? C.orange : null)),
        ]),
      );
}

class _SavedQuote extends StatelessWidget {
  final AppState state;
  final QuoteRec rec;
  const _SavedQuote({required this.state, required this.rec});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        onTap: () => showQuotationSheet(context, state, QuotationInput.fromJson(rec.data)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rec.customer.isEmpty ? rec.number : rec.customer, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text('${rec.number} · ${trimNum(rec.kwp)} kW · ${rec.place}', style: TextStyle(color: C.mute, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(dateText(DateTime.fromMillisecondsSinceEpoch(rec.createdMs)), style: TextStyle(color: C.mute, fontSize: 11.5)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(inr(rec.net), style: TextStyle(color: C.orange, fontWeight: FontWeight.w800)),
            Text('Tap to download', style: TextStyle(color: C.sky, fontSize: 11)),
          ]),
          IconButton(onPressed: () => state.emp.removeQuote(rec.id), icon: Icon(Icons.delete_outline, color: C.red, size: 20)),
        ]),
      ),
    );
  }
}
