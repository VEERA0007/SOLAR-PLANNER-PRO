import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/calc.dart';
import '../core/store.dart';
import '../core/sun.dart';
import 'theme.dart';
import 'widgets.dart';

String __fmtTrim(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

Widget _metricRow(String label, String value, {Color? valueColor, bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(color: C.mute, fontWeight: FontWeight.w600, fontSize: 13.5))),
        Text(value, style: TextStyle(color: valueColor ?? C.text, fontWeight: bold ? FontWeight.w800 : FontWeight.w700, fontSize: 14)),
      ]),
    );

Scaffold _detailShell(BuildContext context, {required String title, required Color accent, required IconData icon, required String heroValue, required String heroSub, required List<Widget> children}) {
  return Scaffold(
    backgroundColor: C.bg,
    appBar: AppBar(
      backgroundColor: C.card,
      surfaceTintColor: Colors.transparent,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: C.card,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: accent.withValues(alpha: .45)),
                ),
                child: Row(children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(color: accent.withValues(alpha: .16), borderRadius: BorderRadius.circular(18)),
                    child: Icon(icon, color: accent, size: 30),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(heroValue, style: TextStyle(color: accent, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -.6)),
                      const SizedBox(height: 2),
                      Text(heroSub, style: TextStyle(color: C.mute, fontSize: 13, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}

/// 1. Potential Solar Gain full-screen drilldown.
class PotentialGainPage extends StatelessWidget {
  final AppState state;
  final double kwp, potentialKwh, soFarKwh, liveKw;
  const PotentialGainPage({super.key, required this.state, required this.kwp, required this.potentialKwh, required this.soFarKwh, required this.liveKw});

  @override
  Widget build(BuildContext context) {
    final irr = state.irr;
    final prPct = (state.pr * 100).toStringAsFixed(1);
    final specificYield = kwp > 0 ? potentialKwh / kwp : 0.0;
    final now = DateTime.now();
    final hourly = <double>[];
    for (var h = 6; h <= 18; h++) {
      final pos = solarPosition(DateTime(now.year, now.month, now.day, h), state.site.lat, state.site.lon);
      final sinA = pos.alt > 0 ? math.sin(pos.alt * math.pi / 180) : 0.0;
      hourly.add(kwp * sinA * state.pr);
    }
    final peak = hourly.fold<double>(0.1, (a, b) => a > b ? a : b);
    return _detailShell(
      context,
      title: 'Potential Solar Gain',
      accent: C.amber,
      icon: Icons.wb_sunny_outlined,
      heroValue: '${potentialKwh.toStringAsFixed(1)} kWh',
      heroSub: 'Forecast today for ${_fmtTrim(kwp)} kWp array',
      children: [
        StatGrid([
          StatTile('Live AC Power', '${liveKw.toStringAsFixed(2)} kW', hi: liveKw > 0),
          StatTile('Generated So Far', '${soFarKwh.toStringAsFixed(2)} kWh'),
          StatTile('Specific Yield', '${specificYield.toStringAsFixed(2)} kWh/kWp'),
          StatTile('Performance Ratio', '$prPct%'),
        ]),
        SectionCard(
          icon: Icons.show_chart,
          iconColor: C.amber,
          title: 'Hourly Generation Profile (6 AM – 6 PM)',
          child: SizedBox(
            height: 120,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < hourly.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        Container(
                          height: (hourly[i] / peak * 84).clamp(4.0, 84.0),
                          decoration: BoxDecoration(
                            color: (i + 6 == now.hour ? C.orange : C.amber).withValues(alpha: i + 6 == now.hour ? 1.0 : .65),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(i % 2 == 0 ? '${i + 6}h' : '', style: TextStyle(color: C.mute, fontSize: 10)),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SectionCard(
          icon: Icons.wb_iridescent_outlined,
          iconColor: C.sky,
          title: 'Live Irradiance & Site Parameters',
          child: Column(children: [
            _metricRow('Global Horizontal Irradiance (GHI)', '${(irr?.ghi ?? 0).round()} W/m²'),
            _metricRow('Direct Normal Irradiance (DNI)', '${(irr?.dni ?? 0).round()} W/m²'),
            _metricRow('Diffuse Horizontal Irradiance (DHI)', '${math.max(0.0, (irr?.ghi ?? 0) - (irr?.dni ?? 0) * math.sin(math.max(0.0, solarPosition(now, state.site.lat, state.site.lon).alt) * math.pi / 180)).round()} W/m²'),
            _metricRow('Cloud Cover', '${(irr?.cloud ?? 0).round()}%'),
            _metricRow('Site Coordinates', '${state.site.lat.toStringAsFixed(4)}, ${state.site.lon.toStringAsFixed(4)}'),
          ]),
        ),
      ],
    );
  }
}

/// 2. Actual Usage full-screen drilldown.
class ActualUsagePage extends StatelessWidget {
  final AppState state;
  final double loadKwh, activeKw;
  final int activeCount;
  const ActualUsagePage({super.key, required this.state, required this.loadKwh, required this.activeKw, required this.activeCount});

  @override
  Widget build(BuildContext context) {
    final dayKwh = state.appliances.fold<double>(0, (sum, a) {
      final d = a.watts * a.qty * a.hours / 1000.0;
      return sum + (a.start >= 6 && a.start <= 17 ? d : d * 0.35);
    });
    final nightKwh = math.max(0.0, loadKwh - dayKwh);
    final sorted = [...state.appliances]..sort((a, b) => (b.watts * b.qty * b.hours).compareTo(a.watts * a.qty * a.hours));
    return _detailShell(
      context,
      title: 'Actual Site Consumption',
      accent: C.sky,
      icon: Icons.monitor_heart_outlined,
      heroValue: '${loadKwh.toStringAsFixed(1)} kWh/day',
      heroSub: '≈ ${(loadKwh * 30).round()} kWh / month · ${state.appliances.length} appliances',
      children: [
        StatGrid([
          StatTile('Active Load Now', '${activeKw.toStringAsFixed(2)} kW', hi: activeKw > 0),
          StatTile('Running Devices', '$activeCount of ${state.appliances.length}'),
          StatTile('Daytime Split', '${dayKwh.toStringAsFixed(1)} kWh'),
          StatTile('Nighttime Split', '${nightKwh.toStringAsFixed(1)} kWh'),
        ]),
        SectionCard(
          icon: Icons.bolt_outlined,
          iconColor: C.blue,
          title: 'Top Power Consumers',
          child: sorted.isEmpty
              ? Text('No appliances configured yet. Add appliances to profile your daily load.', style: TextStyle(color: C.mute, fontSize: 13))
              : Column(children: [
                  for (final a in sorted.take(8))
                    _metricRow(
                      '${a.name} (${a.qty} × ${a.watts.round()} W · ${a.hours.toStringAsFixed(1)} h)',
                      '${(a.watts * a.qty * a.hours / 1000).toStringAsFixed(2)} kWh/d',
                    ),
                ]),
        ),
        SectionCard(
          icon: Icons.receipt_long_outlined,
          iconColor: C.orange,
          title: 'DISCOM Billing Profile',
          child: Column(children: [
            _metricRow('Utility / DISCOM', state.discom.name),
            _metricRow('Current Tariff Slab', state.slabText.isEmpty ? 'Standard' : state.slabText),
            _metricRow('Marginal Tariff Rate', '₹${_fmtTrim(state.unitPrice)} / kWh'),
            _metricRow('Est. Monthly Bill without Solar', '₹${groupIndian(loadKwh * 30 * state.unitPrice)}', bold: true, valueColor: C.orange),
          ]),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.pop(context);
            state.setTab(2);
          },
          icon: const Icon(Icons.tune),
          label: const Text('Open Full Appliance Analysis', style: TextStyle(fontWeight: FontWeight.w800)),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
        ),
      ],
    );
  }
}

/// 3. Net Energy Balance full-screen drilldown.
class NetEnergyBalancePage extends StatelessWidget {
  final AppState state;
  final double genKwh, loadKwh, selfUsedKwh;
  final int offsetPct;
  const NetEnergyBalancePage({super.key, required this.state, required this.genKwh, required this.loadKwh, required this.selfUsedKwh, required this.offsetPct});

  @override
  Widget build(BuildContext context) {
    final net = genKwh - loadKwh;
    final exported = math.max(0.0, net);
    final imported = math.max(0.0, -net);
    final selfPct = genKwh > 0 ? (selfUsedKwh / genKwh * 100).clamp(0, 100).round() : 0;
    final accent = net >= 0 ? C.green : C.amber;
    return _detailShell(
      context,
      title: net >= 0 ? 'Net Grid Surplus' : 'Net Grid Deficit',
      accent: accent,
      icon: Icons.compare_arrows,
      heroValue: '${net >= 0 ? '+' : '-'}${net.abs().toStringAsFixed(1)} kWh',
      heroSub: net >= 0 ? 'Net energy exported to DISCOM grid today' : 'Net grid import required today',
      children: [
        StatGrid([
          StatTile('Solar Generation', '${genKwh.toStringAsFixed(1)} kWh', hi: true),
          StatTile('Site Demand', '${loadKwh.toStringAsFixed(1)} kWh'),
          StatTile('Solar Offset', '$offsetPct%', hi: offsetPct >= 75),
          StatTile('Self-Consumption', '$selfPct%'),
        ]),
        SectionCard(
          icon: Icons.electrical_services_outlined,
          iconColor: C.orange,
          title: 'Daily Energy Flow Breakdown',
          child: Column(children: [
            _metricRow('Direct Solar Self-Use', '${selfUsedKwh.toStringAsFixed(2)} kWh', valueColor: C.green, bold: true),
            _metricRow('Surplus Exported to Grid', '${exported.toStringAsFixed(2)} kWh', valueColor: C.sky),
            _metricRow('Grid Import Needed', '${imported.toStringAsFixed(2)} kWh', valueColor: imported > 0 ? C.amber : C.mute),
            Divider(color: C.line, height: 18),
            _metricRow('30-Day Net Balance Forecast', '${net >= 0 ? '+' : '-'}${(net.abs() * 30).round()} kWh/mo', bold: true, valueColor: accent),
            _metricRow('Export Feed-in / Banking', state.exportRate == null ? 'Net Metering Unit Banking' : '₹${state.exportRate!.toStringAsFixed(2)} / kWh'),
          ]),
        ),
      ],
    );
  }
}

/// 4. Financial Value & Environmental Impact full-screen drilldown.
class FinancialValuePage extends StatelessWidget {
  final AppState state;
  final double genKwh, usedKwh;
  const FinancialValuePage({super.key, required this.state, required this.genKwh, required this.usedKwh});

  @override
  Widget build(BuildContext context) {
    final exported = math.max(0.0, genKwh - usedKwh);
    final selfSave = usedKwh * state.unitPrice;
    final expCredit = exported * (state.exportRate ?? state.unitPrice * 0.45);
    final dailyTotal = selfSave + expCredit;
    final monthlyTotal = dailyTotal * 30;
    final annualTotal = dailyTotal * 365;
    final co2Daily = genKwh * kCo2PerKwh;
    final co2AnnualKg = co2Daily * 365;
    final treesEq = (co2AnnualKg / 21.0).round();
    return _detailShell(
      context,
      title: 'Financial Value & Carbon Impact',
      accent: C.green,
      icon: Icons.auto_awesome,
      heroValue: '₹${groupIndian(dailyTotal)}',
      heroSub: 'Estimated value generated today @ ₹${_fmtTrim(state.unitPrice)}/kWh',
      children: [
        StatGrid([
          StatTile('Monthly Savings', '₹${groupIndian(monthlyTotal)}', hi: true),
          StatTile('Annual Savings', '₹${groupIndian(annualTotal)}', hi: true),
          StatTile('CO₂ Avoided Today', '${fmt1(co2Daily)} kg'),
          StatTile('Annual Trees Eq.', '$treesEq trees'),
        ]),
        SectionCard(
          icon: Icons.account_balance_wallet_outlined,
          iconColor: C.green,
          title: 'Savings Breakdown',
          child: Column(children: [
            _metricRow('Direct Bill Offset (Self-Consumed)', '₹${groupIndian(selfSave)} / day', valueColor: C.green, bold: true),
            _metricRow('Export / Net-Metering Credit', '₹${groupIndian(expCredit)} / day', valueColor: C.sky),
            _metricRow('DISCOM Tariff Applied', '₹${_fmtTrim(state.unitPrice)} / kWh (${state.discom.name})'),
            _metricRow('25-Year Cumulative Value', '₹${groupIndian(annualTotal * 25)}', bold: true, valueColor: C.orange),
          ]),
        ),
        SectionCard(
          icon: Icons.eco_outlined,
          iconColor: C.green,
          title: 'Clean Energy & Environmental Impact',
          child: Column(children: [
            _metricRow('Daily Carbon Offset', '${fmt1(co2Daily)} kg CO₂'),
            _metricRow('Annual Carbon Offset', '${(co2AnnualKg / 1000).toStringAsFixed(2)} tonnes CO₂'),
            _metricRow('Coal Burn Avoided / Year', '${(genKwh * 365 * 0.42).round()} kg'),
            _metricRow('Mature Trees Equivalent', '$treesEq trees / year', valueColor: C.green, bold: true),
          ]),
        ),
      ],
    );
  }
}
