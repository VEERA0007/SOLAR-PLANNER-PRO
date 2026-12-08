import 'package:flutter/material.dart';
import '../core/backend_service.dart';
import '../core/calc.dart';
import 'theme.dart';
import 'widgets.dart';

String brandLabel(String id) => kInverterBrands.where((b) => b.$1 == id).map((b) => b.$2).firstOrNull ?? id;

String syncedAgo(int ms) {
  if (ms <= 0) return 'never';
  final m = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms)).inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '$m min ago';
  if (m < 1440) return '${m ~/ 60} h ago';
  return '${m ~/ 1440} d ago';
}

Color statusColor(String status) {
  switch (status.toLowerCase()) {
    case 'online':
      return C.green;
    case 'fault':
      return C.red;
    case 'offline':
      return C.red;
    default:
      return C.amber;
  }
}

/// One "label ....... value" row used in the inverter detail cards.
class InfoRow extends StatelessWidget {
  final String label, value;
  const InfoRow(this.label, this.value, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: Text(label, style: TextStyle(color: C.mute, fontWeight: FontWeight.w600, fontSize: 13))),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Text(value.isEmpty ? '-' : value, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
          ),
        ]),
      );
}

/// Inverter model and specification as reported by the manufacturer portal.
class InverterSpecCard extends StatelessWidget {
  final InverterSnapshot snap;
  const InverterSpecCard({super.key, required this.snap});

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      icon: Icons.memory_outlined,
      title: 'Inverter model & specification',
      tag: Tag(snap.plantStatus.toUpperCase(), statusColor(snap.plantStatus)),
      child: Column(children: [
        InfoRow('Manufacturer', brandLabel(snap.brand)),
        InfoRow('Model', snap.model.isEmpty ? 'Not reported by the portal' : snap.model),
        InfoRow('Serial number', snap.serial.isEmpty ? 'Not reported by the portal' : snap.serial),
        InfoRow('Rated power', snap.ratedKw > 0 ? '${fmtTrim2(snap.ratedKw)} kW' : 'Not reported by the portal'),
        for (final e in snap.specs.entries) InfoRow(e.key, e.value),
        InfoRow('Data logger', snap.loggerStatus),
        if (snap.gridVoltageV != null) InfoRow('Grid voltage', '${snap.gridVoltageV!.toStringAsFixed(0)} V'),
        if (snap.inverterTempC != null) InfoRow('Inverter temperature', '${snap.inverterTempC!.toStringAsFixed(0)} °C'),
        if (snap.batterySocPct != null) InfoRow('Battery charge', '${snap.batterySocPct!.toStringAsFixed(0)} %'),
        InfoRow('Last synced', syncedAgo(snap.syncedAt)),
      ]),
    );
  }
}

String fmtTrim2(double v) {
  final t = v.toStringAsFixed(2);
  return t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// The generation numbers of one plant: live power, today, month, total and the last days.
class PlantGenerationCard extends StatelessWidget {
  final InverterSnapshot snap;
  const PlantGenerationCard({super.key, required this.snap});

  Widget _kpi(String label, String val, Color c) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: C.mute, fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          FittedBox(fit: BoxFit.scaleDown, child: Text(val, style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 15))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final logs = snap.dailyLogs.length > 14 ? snap.dailyLogs.sublist(snap.dailyLogs.length - 14) : snap.dailyLogs;
    return SectionCard(
      icon: Icons.insights,
      iconColor: C.green,
      title: 'Generation',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: _kpi('Live power', '${snap.currentKw.toStringAsFixed(2)} kW', C.orange)),
          const SizedBox(width: 8),
          Expanded(child: _kpi('Today', '${fmt1(snap.todayKwh)} kWh', C.green)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _kpi('This month', snap.monthKwh > 0 ? '${fmt1(snap.monthKwh)} kWh' : '-', C.sky)),
          const SizedBox(width: 8),
          Expanded(child: _kpi('Lifetime', '${groupIndian(snap.totalKwh)} kWh', C.purple)),
        ]),
        if (logs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Recent daily generation (kWh)', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 11.5)),
          const SizedBox(height: 6),
          BarChart(
            height: 120,
            series: [BarSeries('kWh', [for (final d in logs) d.kwh], C.green)],
            labels: [for (final d in logs) d.date.length >= 2 ? d.date.substring(d.date.length - 2) : d.date],
          ),
        ],
      ]),
    );
  }
}
