import 'package:flutter/material.dart';
import '../core/calc.dart';
import '../core/fleet.dart';
import '../core/store.dart';
import 'inv_widgets.dart';
import 'inverter_sync_sheet.dart';
import 'om_alerts.dart';
import 'theme.dart';
import 'widgets.dart';

/// Employee only: every connected inverter plant, with the values of the selected one below.
class InverterTab extends StatelessWidget {
  final AppState state;
  const InverterTab({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final s = state;
        final plants = s.fleet;
        final sel = s.activePlant;
        return RefreshIndicator(
          onRefresh: () => s.refreshInverters(force: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 0, 12),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Inverters', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(plants.isEmpty ? 'Connect a plant to start' : '${plants.length} plant${plants.length == 1 ? '' : 's'} connected', style: TextStyle(color: C.mute, fontSize: 13.5)),
                    ]),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Refresh all',
                    onPressed: s.refreshing || plants.isEmpty ? null : () => s.refreshInverters(force: true),
                    icon: s.refreshing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)) : const Icon(Icons.sync),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    onPressed: () => showInverterSyncDialog(context, s),
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text('Add plant', style: TextStyle(fontWeight: FontWeight.w800)),
                    style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  ),
                ]),
              ),
              if (plants.isEmpty) _Empty(onAdd: () => showInverterSyncDialog(context, s)) else ...[
                _FleetSummary(plants: plants),
                const SizedBox(height: 4),
                _PlantPicker(state: s, plants: plants, selectedId: sel?.id ?? ''),
                const SizedBox(height: 12),
                if (sel != null) _PlantDetail(state: s, plant: sel),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onAdd;
  const _Empty({required this.onAdd});
  @override
  Widget build(BuildContext context) => Panel(
        child: Column(children: [
          Icon(Icons.electric_bolt_outlined, size: 44, color: C.orange),
          const SizedBox(height: 10),
          const Text('No inverter connected', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            'Log in with the manufacturer website account, or use API integration. One account can bring in every plant it holds.',
            textAlign: TextAlign.center,
            style: TextStyle(color: C.mute, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Connect an inverter', style: TextStyle(fontWeight: FontWeight.w800)),
            style: FilledButton.styleFrom(backgroundColor: C.orange, foregroundColor: Colors.white, minimumSize: const Size(220, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
          ),
        ]),
      );
}

class _FleetSummary extends StatelessWidget {
  final List<FleetPlant> plants;
  const _FleetSummary({required this.plants});
  @override
  Widget build(BuildContext context) {
    var online = 0, live = 0.0, today = 0.0, kw = 0.0;
    for (final p in plants) {
      final sn = p.snap;
      if (sn == null) continue;
      if (sn.plantStatus.toLowerCase() == 'online') online++;
      live += sn.currentKw;
      today += sn.todayKwh;
      kw += sn.ratedKw;
    }
    return StatGrid([
      StatTile('Plants online', '$online of ${plants.length}', hi: online < plants.length),
      StatTile('Installed capacity', kw > 0 ? '${fmtTrim2(kw)} kW' : '-'),
      StatTile('Live output', '${live.toStringAsFixed(2)} kW'),
      StatTile('Generated today', '${fmt1(today)} kWh'),
    ]);
  }
}

/// Every plant as a tappable row. Picking one changes the details shown below.
class _PlantPicker extends StatelessWidget {
  final AppState state;
  final List<FleetPlant> plants;
  final String selectedId;
  const _PlantPicker({required this.state, required this.plants, required this.selectedId});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Text('Select a plant', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5)),
      ),
      for (final p in plants)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            radius: 18,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            border: p.id == selectedId ? C.orange : null,
            onTap: () => state.selectPlant(p.id),
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: statusColor(p.snap?.plantStatus ?? 'offline').withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
                child: Icon(p.id == selectedId ? Icons.check_circle : Icons.solar_power_outlined, color: statusColor(p.snap?.plantStatus ?? 'offline'), size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                  Text(
                    p.snap == null
                        ? (p.error.isNotEmpty ? p.error : 'Not synced yet')
                        : '${brandLabel(p.snap!.brand)} · ${p.snap!.currentKw.toStringAsFixed(2)} kW · ${fmt1(p.snap!.todayKwh)} kWh today',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.error.isNotEmpty && p.snap == null ? C.red : C.mute, fontSize: 12),
                  ),
                ]),
              ),
              const SizedBox(width: 6),
              Tag((p.snap?.plantStatus ?? 'no data').toUpperCase(), statusColor(p.snap?.plantStatus ?? 'offline')),
            ]),
          ),
        ),
    ]);
  }
}

class _PlantDetail extends StatelessWidget {
  final AppState state;
  final FleetPlant plant;
  const _PlantDetail({required this.state, required this.plant});

  @override
  Widget build(BuildContext context) {
    final snap = plant.snap;
    final alerts = state.prefs.omAlerts ? buildOmAlerts([plant], lat: state.site.lat, lon: state.site.lon) : const <OmAlert>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Row(children: [
          Expanded(child: Text(plant.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis)),
          TextButton.icon(
            onPressed: () => showInverterSyncDialog(context, state, plant: plant),
            icon: const Icon(Icons.settings_input_component_outlined, size: 18),
            label: const Text('Connection'),
          ),
        ]),
      ),
      if (plant.error.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.amber.withValues(alpha: .1), borderRadius: BorderRadius.circular(14), border: Border.all(color: C.amber.withValues(alpha: .5))),
          child: Text('${plant.error}${snap != null ? ' Showing the last values received ${syncedAgo(snap.syncedAt)}.' : ''}', style: TextStyle(color: C.amber, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ),
      if (snap == null)
        Panel(child: Text('No data from this plant yet. Open Connection and sign in again.', style: TextStyle(color: C.mute)))
      else ...[
        PlantGenerationCard(snap: snap),
        InverterSpecCard(snap: snap),
      ],
      SectionCard(
        icon: Icons.notifications_active_outlined,
        iconColor: alerts.isEmpty ? C.green : C.orange,
        title: 'O&M alerts for this plant',
        tag: Tag(alerts.isEmpty ? 'All clear' : '${alerts.length} open', alerts.isEmpty ? C.green : C.amber),
        child: alerts.isEmpty
            ? Text('No open alerts.', style: TextStyle(color: C.mute, fontSize: 13))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final a in alerts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(a.level == AlertLevel.critical ? Icons.error_outline : Icons.warning_amber_rounded, size: 18, color: a.level == AlertLevel.critical ? C.red : C.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(a.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                          Text(a.detail, style: TextStyle(color: C.mute, fontSize: 12.5, height: 1.3)),
                        ]),
                      ),
                    ]),
                  ),
              ]),
      ),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: state.refreshing ? null : () => state.refreshInverters(force: true),
            icon: const Icon(Icons.sync, size: 18),
            label: const Text('Refresh now'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => showOmAlertsPopup(context, state),
            icon: const Icon(Icons.notifications_outlined, size: 18),
            label: const Text('All plants alerts'),
          ),
        ),
      ]),
    ]);
  }
}
