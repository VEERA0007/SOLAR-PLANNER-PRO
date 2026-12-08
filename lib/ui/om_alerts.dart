import 'package:flutter/material.dart';
import '../core/emp_data.dart';
import '../core/fleet.dart';
import '../core/store.dart';
import 'inv_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

Color _levelColor(AlertLevel l) => l == AlertLevel.critical ? C.red : (l == AlertLevel.warning ? C.amber : C.sky);
IconData _levelIcon(AlertLevel l) => l == AlertLevel.critical ? Icons.error_outline : (l == AlertLevel.warning ? Icons.warning_amber_rounded : Icons.info_outline);
String _levelName(AlertLevel l) => l == AlertLevel.critical ? 'Critical' : (l == AlertLevel.warning ? 'Warning' : 'Info');

/// Small round O&M bell with the number of open alerts. Opens the O&M popup.
class OmBadgeButton extends StatelessWidget {
  final AppState state;
  const OmBadgeButton({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final alerts = state.prefs.omAlerts ? state.omAlerts : const <OmAlert>[];
    final crit = alerts.any((a) => a.level == AlertLevel.critical);
    final color = alerts.isEmpty ? C.green : (crit ? C.red : C.amber);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showOmAlertsPopup(context, state),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: .5))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(alerts.isEmpty ? Icons.verified_outlined : Icons.notifications_active_outlined, size: 16, color: color),
          const SizedBox(width: 4),
          Text(alerts.isEmpty ? 'O&M' : 'O&M ${alerts.length}', style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
        ]),
      ),
    );
  }
}

/// The O&M popup window (Home). It shows the same alerts as Settings > Alerts.
Future<void> showOmAlertsPopup(BuildContext context, AppState s) => showDialog<void>(
      context: context,
      builder: (ctx) {
        final h = MediaQuery.of(ctx).size.height;
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560, maxHeight: h * .85),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
                child: Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: C.chipSun, shape: BoxShape.circle),
                    child: Icon(Icons.notifications_active_outlined, color: C.orange),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('O&M alerts', style: TextStyle(fontSize: 18.5, fontWeight: FontWeight.w800)),
                      Text(s.isEmployee ? 'All connected inverters' : 'Your inverter', style: TextStyle(color: C.mute, fontSize: 12.5)),
                    ]),
                  ),
                  IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
                ]),
              ),
              Divider(color: C.line, height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: OmAlertsList(state: s),
                ),
              ),
            ]),
          ),
        );
      },
    );

/// Alert cards for the signed-in user: a customer sees the one inverter, an employee sees every
/// inverter in the fleet, worst first. Rebuilds when the state changes.
class OmAlertsList extends StatelessWidget {
  final AppState state;
  const OmAlertsList({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final s = state;
        final plants = s.alertPlants;
        final alerts = s.prefs.omAlerts ? s.omAlerts : const <OmAlert>[];
        final children = <Widget>[];

        if (!s.prefs.omAlerts) {
          children.add(_note(Icons.notifications_off_outlined, C.mute, 'O&M alerts are switched off in Settings > Alerts.'));
        } else if (plants.isEmpty) {
          children.add(_note(
            Icons.electric_bolt_outlined,
            C.mute,
            s.isEmployee ? 'No inverter is connected yet. Open the Inverter tab and add a plant to start monitoring.' : 'Connect your inverter on the Home screen to see O&M alerts.',
          ));
        } else if (alerts.isEmpty) {
          children.add(_note(Icons.check_circle_outline, C.green, 'All clear. No open O&M alerts on ${plants.length == 1 ? 'your inverter' : '${plants.length} inverters'}.'));
        } else {
          final crit = alerts.where((a) => a.level == AlertLevel.critical).length;
          final warn = alerts.where((a) => a.level == AlertLevel.warning).length;
          children.add(Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Tag('$crit critical', crit > 0 ? C.red : C.mute),
              const SizedBox(width: 8),
              Tag('$warn warning', warn > 0 ? C.amber : C.mute),
            ]),
          ));
          for (final a in alerts) {
            children.add(OmAlertCard(a: a, showPlant: s.isEmployee, onOpen: s.isEmployee
                ? () {
                    s.selectPlant(a.plantId);
                    s.setTab(3);
                    Navigator.of(context).maybePop();
                  }
                : null));
          }
        }

        if (plants.isNotEmpty) {
          children.add(const SizedBox(height: 6));
          children.add(Row(children: [
            Expanded(
              child: Text(
                s.lastInverterRefresh == null ? 'Not refreshed yet' : 'Checked ${syncedAgo(s.lastInverterRefresh!.millisecondsSinceEpoch)}',
                style: TextStyle(color: C.mute, fontSize: 12),
              ),
            ),
            TextButton.icon(
              onPressed: s.refreshing ? null : () => s.refreshInverters(force: true),
              icon: s.refreshing ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh, size: 18),
              label: const Text('Check now'),
            ),
          ]));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
      },
    );
  }

  Widget _note(IconData icon, Color c, String text) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: c, size: 22),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: C.text, fontSize: 13.5, height: 1.35))),
        ]),
      );
}

class OmAlertCard extends StatelessWidget {
  final OmAlert a;
  final bool showPlant;
  final VoidCallback? onOpen;
  const OmAlertCard({required this.a, required this.showPlant, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final c = _levelColor(a.level);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: c.withValues(alpha: .08), borderRadius: BorderRadius.circular(16), border: Border.all(color: c.withValues(alpha: .45))),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(_levelIcon(a.level), color: c, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                  Text(_levelName(a.level), style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: 11.5)),
                ]),
                if (showPlant) Padding(padding: const EdgeInsets.only(top: 2), child: Text(a.plantName, style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 12.5))),
                const SizedBox(height: 4),
                Text(a.detail, style: TextStyle(color: C.mute, fontSize: 12.5, height: 1.35)),
                const SizedBox(height: 4),
                Text(a.atMs > 0 ? '${dateText(DateTime.fromMillisecondsSinceEpoch(a.atMs))} · ${clockText(a.atMs)}' : '', style: TextStyle(color: C.mute, fontSize: 11)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
