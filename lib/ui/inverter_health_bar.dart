import 'dart:async';
import 'package:flutter/material.dart';
import '../core/fleet.dart';
import '../core/store.dart';
import 'inv_widgets.dart' show syncedAgo;
import 'theme.dart';
import 'widgets.dart';

/// Real-time Inverter Logger Connection Health Badge (ONLINE / STALE / OFFLINE + heartbeat age).
class LoggerConnectionHealthBadge extends StatelessWidget {
  final FleetPlant plant;
  const LoggerConnectionHealthBadge({super.key, required this.plant});

  @override
  Widget build(BuildContext context) {
    final snap = plant.snap;
    final ageMin = snap == null ? 9999 : ((DateTime.now().millisecondsSinceEpoch - snap.syncedAt) / 60000).floor();
    final isOffline = snap == null || snap.loggerStatus.toLowerCase().contains('off') || snap.plantStatus.toLowerCase() == 'offline';
    final isStale = !isOffline && ageMin > 20;
    final color = isOffline ? C.red : (isStale ? C.amber : C.green);
    final label = isOffline ? 'LOGGER OFFLINE' : (isStale ? 'STALE DATA' : 'LOGGER ONLINE');
    final sub = snap == null
        ? 'No telemetry received yet'
        : 'Brand: ${snap.brand.toUpperCase()} · Last heartbeat: ${syncedAgo(snap.syncedAt)} · ${snap.loggerStatus}';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: .45)),
      ),
      child: Row(children: [
        Container(
          width: 11,
          height: 11,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: .4)),
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(color: C.mute, fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
        Icon(isOffline ? Icons.wifi_off_rounded : (isStale ? Icons.sync_problem : Icons.wifi_tethering), color: color, size: 20),
      ]),
    );
  }
}

/// Interactive Live Inverter Sync Control Bar with auto-poll intervals (30s / 1m / 5m / Manual),
/// Pause/Resume toggle, and Force Refresh button.
class LiveSyncControlBar extends StatefulWidget {
  final AppState state;
  const LiveSyncControlBar({super.key, required this.state});

  @override
  State<LiveSyncControlBar> createState() => _LiveSyncControlBarState();
}

class _LiveSyncControlBarState extends State<LiveSyncControlBar> {
  static const _intervals = [0, 30, 60, 300]; // Manual, 30s, 1m, 5m
  int _intervalSec = 60;
  bool _paused = false;
  int _countdown = 60;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    if (_intervalSec <= 0 || _paused) return;
    _countdown = _intervalSec;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _paused || _intervalSec <= 0) return;
      if (_countdown <= 1) {
        _countdown = _intervalSec;
        if (!widget.state.refreshing) {
          widget.state.refreshInverters(force: true);
        }
      } else {
        setState(() => _countdown--);
      }
    });
  }

  String _label(int s) => s == 0 ? 'Manual' : (s < 60 ? '${s}s' : '${s ~/ 60}m');

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return Panel(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.bolt, size: 18, color: _paused || _intervalSec == 0 ? C.mute : C.green),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _intervalSec == 0
                  ? 'Live Auto-Sync: Manual'
                  : (_paused ? 'Live Auto-Sync: Paused' : 'Live Sync every ${_label(_intervalSec)} · next in ${_countdown}s'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
          ),
          IconButton(
            tooltip: _paused ? 'Resume auto-sync' : 'Pause auto-sync',
            visualDensity: VisualDensity.compact,
            onPressed: _intervalSec == 0
                ? null
                : () {
                    setState(() => _paused = !_paused);
                    _startTimer();
                  },
            icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 20, color: C.sky),
          ),
          IconButton(
            tooltip: 'Sync now',
            visualDensity: VisualDensity.compact,
            onPressed: s.refreshing
                ? null
                : () {
                    _countdown = _intervalSec;
                    s.refreshInverters(force: true);
                  },
            icon: s.refreshing
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(Icons.sync, size: 19, color: C.orange),
          ),
        ]),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            for (final sec in _intervals)
              ChoiceChip(
                label: Text(_label(sec), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                selected: _intervalSec == sec,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  setState(() {
                    _intervalSec = sec;
                    _paused = false;
                  });
                  _startTimer();
                },
              ),
          ],
        ),
      ]),
    );
  }
}
