import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/calc.dart';
import '../core/quotation.dart';
import '../core/store.dart';
import 'emp_quotation.dart';
import 'quotation_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

/// Quick Estimator: bill or units in, system size, cost, subsidy, saving and payback out in seconds.
/// The numbers come from the same engine as the quotation, so what you see is what the PDF shows.
class QuickEstimatePage extends StatefulWidget {
  final AppState state;
  const QuickEstimatePage({super.key, required this.state});
  @override
  State<QuickEstimatePage> createState() => _QuickEstimatePageState();
}

class _QuickEstimatePageState extends State<QuickEstimatePage> {
  bool byBill = true;
  bool dcr = true;
  String category = 'Residential';
  late final TextEditingController amount = TextEditingController();
  late final TextEditingController tariff = TextEditingController(text: widget.state.site.tariff.toStringAsFixed(2));
  final name = TextEditingController();
  final mobile = TextEditingController();
  final place = TextEditingController();

  AppState get s => widget.state;

  @override
  void dispose() {
    for (final c in [amount, tariff, name, mobile, place]) {
      c.dispose();
    }
    super.dispose();
  }

  double _d(TextEditingController c, double def) => double.tryParse(c.text.trim()) ?? def;

  QuotationInput? _input({bool quickProposal = true}) {
    if (validateNumText(amount.text, min: 1, allowZero: false, required: true) != null ||
        validateNumText(tariff.text, min: 0.5, max: 50, allowZero: false, required: true) != null) {
      return null;
    }
    final a = _d(amount, 0);
    final t = _d(tariff, 0);
    if (a <= 0 || t <= 0) return null;
    final std = dcr ? 'DCR' : 'Non-DCR';
    final e = EstimateInput(
      mode: byBill ? 'bill' : 'units',
      monthlyBill: byBill ? a : 0,
      monthlyUnits: byBill ? 0 : a,
      tariff: t,
      yieldPerKwDay: s.locationYield,
      costPerKw: 62000 * 1.089,
      category: category == 'Residential' ? 'residential' : (category == 'Agricultural' ? 'agricultural' : 'commercial'),
      dcr: dcr,
      subsidy: category == 'Residential' && dcr,
    );
    final first = calculate(e);
    // price per kW depends on the size, so work it out and calculate once more
    e.costPerKw = defaultRatePerKw(first.kw, std, 'On-Grid') * 1.089;
    final r = calculate(e);
    return quotationFromEstimate(
      e: e,
      r: r,
      customerName: name.text.trim(),
      customerMobile: mobile.text.trim(),
      sitePlace: place.text.trim().isNotEmpty ? place.text.trim() : '',
      monthlyYield: monthlyYieldFor(s),
      quickProposal: quickProposal,
    );
  }

  Widget _toggle(String label, bool on, VoidCallback tap) => Expanded(
        child: GestureDetector(
          onTap: tap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: on ? C.orange : C.card2, borderRadius: BorderRadius.circular(14), border: Border.all(color: on ? C.orange : C.line)),
            child: Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: on ? Colors.white : C.text)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final q = _input();
    final quote = q == null ? null : Quotation.build(q);
    final r = quote?.est;
    return Scaffold(
      appBar: AppBar(title: const Text('Quick Estimator', style: TextStyle(fontWeight: FontWeight.w800))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
              children: [
                SectionCard(
                  icon: Icons.bolt_outlined,
                  title: 'Customer usage',
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      _toggle('Monthly bill', byBill, () => setState(() => byBill = true)),
                      const SizedBox(width: 8),
                      _toggle('Units (kWh)', !byBill, () => setState(() => byBill = false)),
                    ]),
                    FieldLabel(byBill ? 'Average monthly bill (Rs.)' : 'Average monthly units (kWh)'),
                    TextField(
                      controller: amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: plainField(error: validateNumText(amount.text, min: 1, allowZero: false)).copyWith(hintText: byBill ? 'Enter monthly bill' : 'Enter monthly units'),
                      onChanged: (_) => setState(() {}),
                    ),
                    const FieldLabel('Tariff (Rs. per unit)'),
                    TextField(
                      controller: tariff,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: plainField(error: validateNumText(tariff.text, min: 0.5, max: 50, allowZero: false)).copyWith(hintText: 'Enter tariff'),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    Row(children: [
                      _toggle('Residential', category == 'Residential', () {
                        setState(() { category = 'Residential'; tariff.text = s.st.cat('domestic').marginal(300).toStringAsFixed(2); });
                      }),
                      const SizedBox(width: 8),
                      _toggle('Commercial', category == 'Commercial', () {
                        setState(() { category = 'Commercial'; tariff.text = s.st.cat('commercial').marginal(300).toStringAsFixed(2); });
                      }),
                      const SizedBox(width: 8),
                      _toggle('Agricultural', category == 'Agricultural', () {
                        setState(() { category = 'Agricultural'; tariff.text = s.st.cat('agricultural').marginal(300).toStringAsFixed(2); });
                      }),
                    ]),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: dcr,
                      onChanged: (v) => setState(() => dcr = v),
                      title: const Text('DCR modules (subsidy eligible)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    ),
                  ]),
                ),
                if (quote == null || r == null)
                  Panel(child: Text('Enter the bill or units to see the estimate.', style: TextStyle(color: C.mute)))
                else ...[
                  Panel(
                    radius: 22,
                    border: C.orange,
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Recommended system', style: TextStyle(color: C.mute, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      const SizedBox(height: 2),
                      Text('${quote.capacityKwp.toStringAsFixed(2)} kWp', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: C.orange)),
                      Text('${r.panels} panels x ${r.panelWp.round()} Wp · roof about ${r.roofSqft.round()} sq ft', style: TextStyle(color: C.mute, fontSize: 12.5)),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  StatGrid([
                    StatTile('Gross cost (incl. GST)', inr(quote.grossCost)),
                    StatTile('Subsidy', quote.subsidy > 0 ? inr(quote.subsidy) : 'Not applicable'),
                    StatTile('Net payable', inr(quote.netPayable), hi: true),
                    StatTile('Payback', quote.payback == null ? '-' : '${fmt1(quote.payback!)} years'),
                    StatTile('Generation per year', '${groupIndian(quote.annualGen)} kWh'),
                    StatTile('Saving per month', inr(r.monthlySaving)),
                    StatTile('25-year profit', inr(r.lifetimeProfit)),
                    StatTile('CO2 avoided / year', '${fmt1(r.co2Tonnes)} t'),
                  ]),
                  SectionCard(
                    icon: Icons.person_outline,
                    title: 'For the quotation (optional here)',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: plainField().copyWith(hintText: 'Customer name')),
                      const SizedBox(height: 10),
                      TextField(controller: mobile, keyboardType: TextInputType.phone, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')), LengthLimitingTextInputFormatter(14)], decoration: plainField().copyWith(hintText: 'Mobile number')),
                      const SizedBox(height: 10),
                      TextField(controller: place, textCapitalization: TextCapitalization.words, decoration: plainField().copyWith(hintText: 'Site place')),
                    ]),
                  ),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => showQuotationSheet(context, s, _input(quickProposal: true)!),
                        icon: const Icon(Icons.description_outlined, size: 20),
                        label: const Text('PDF / Word', style: TextStyle(fontWeight: FontWeight.w800)),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuotationPage(state: s, initial: _input(quickProposal: false)))),
                        icon: const Icon(Icons.tune, size: 20),
                        label: const Text('Full form', style: TextStyle(fontWeight: FontWeight.w800)),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Text('Estimate only. Final design, cost and subsidy depend on the site survey and DISCOM approval.', textAlign: TextAlign.center, style: TextStyle(color: C.mute, fontSize: 11.5)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
