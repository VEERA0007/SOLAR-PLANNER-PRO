import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../core/store.dart';
import '../core/sun.dart';
import 'theme.dart';
import 'widgets.dart';

String _clock(DateTime? d) {
  if (d == null) return '--:--';
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// Full-screen Weather & Live Solar Irradiance Diagnostics Page.
class WeatherDetailPage extends StatelessWidget {
  final AppState state;
  const WeatherDetailPage({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final now = DateTime.now();
        final site = state.site;
        final irr = state.irr;
        final info = dayInfo(now, site.lat, site.lon);
        final pos = solarPosition(now, site.lat, site.lon);
        final clear = clearSky(pos.alt);
        final cloud = irr?.cloud ?? 0;
        final monthPsh = state.monthly?.forMonth(now.month) ?? (irr?.psh ?? 0.0);
        final daylightH = (info.rise != null && info.set != null) ? info.set!.difference(info.rise!).inMinutes / 60.0 : 0.0;
        final liveGhi = irr?.ghi ?? clear.ghi;
        final liveDni = irr?.dni ?? clear.dni;
        final liveDhi = math.max(0.0, liveGhi - liveDni * math.sin(math.max(0.0, pos.alt) * math.pi / 180));
        final skyLabel = cloud < 20
            ? 'Clear Sky · Optimal Yield'
            : cloud < 50
                ? 'Partly Cloudy · Good Yield'
                : cloud < 80
                    ? 'Cloudy · Moderate Diffusion'
                    : 'Overcast · Low Direct Beam';
        final skyColor = cloud < 20 ? C.green : (cloud < 50 ? C.amber : C.sky);

        return Scaffold(
          backgroundColor: C.bg,
          appBar: AppBar(
            backgroundColor: C.card,
            surfaceTintColor: Colors.transparent,
            title: const Text('Solar Weather & Irradiance', style: TextStyle(fontWeight: FontWeight.w800)),
            actions: [
              IconButton(
                tooltip: 'Refresh weather',
                onPressed: state.syncing ? null : () => state.sync(),
                icon: state.syncing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                  children: [
                    Panel(
                      radius: 24,
                      padding: const EdgeInsets.all(18),
                      child: Row(children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(color: skyColor.withValues(alpha: .16), borderRadius: BorderRadius.circular(18)),
                          child: Icon(pos.alt > 0 ? Icons.wb_sunny_outlined : Icons.nightlight_outlined, color: skyColor, size: 30),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(site.city, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                            Text(skyLabel, style: TextStyle(color: skyColor, fontWeight: FontWeight.w700, fontSize: 13.5)),
                            Text('Lat ${site.lat.toStringAsFixed(4)} · Lon ${site.lon.toStringAsFixed(4)}', style: TextStyle(color: C.mute, fontSize: 12)),
                          ]),
                        ),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text('${liveGhi.round()} W/m²', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                          Text('Cloud ${cloud.round()}%', style: TextStyle(color: C.mute, fontSize: 12)),
                        ]),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    StatGrid([
                      StatTile('Live GHI', '${liveGhi.round()} W/m²', hi: true),
                      StatTile('Direct DNI', '${liveDni.round()} W/m²'),
                      StatTile('Diffuse DHI', '${liveDhi.round()} W/m²'),
                      StatTile('Peak Sun Hours', '${monthPsh.toStringAsFixed(2)} h/d', hi: true),
                    ]),
                    SectionCard(
                      icon: Icons.wb_twilight_outlined,
                      iconColor: C.orange,
                      title: 'Solar Astronomy & Daylight Window',
                      child: Column(children: [
                        _row('Sunrise', _clock(info.rise)),
                        _row('Solar Noon (Peak Sun)', _clock(info.noon), highlight: true),
                        _row('Sunset', _clock(info.set)),
                        _row('Daylight Length', '${daylightH.toStringAsFixed(1)} hours'),
                        _row('Current Sun Elevation', '${pos.alt.toStringAsFixed(1)}°'),
                        _row('Current Sun Azimuth', '${pos.az.toStringAsFixed(1)}°'),
                      ]),
                    ),
                    SectionCard(
                      icon: Icons.schedule,
                      iconColor: C.sky,
                      title: 'Hourly Solar Elevation & Clear-Sky GHI',
                      child: Column(children: [
                        for (var h = 6; h <= 18; h += 2)
                          Builder(builder: (_) {
                            final p = solarPosition(DateTime(now.year, now.month, now.day, h), site.lat, site.lon);
                            final cs = clearSky(p.alt);
                            final label = h == 12 ? '12:00 PM' : (h < 12 ? '$h:00 AM' : '${h - 12}:00 PM');
                            return _row(
                              '$label  (Alt ${p.alt.toStringAsFixed(0)}° · Az ${p.az.toStringAsFixed(0)}°)',
                              '${cs.ghi.round()} W/m²',
                              highlight: h == now.hour || h == now.hour - 1,
                            );
                          }),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _row(String k, String v, {bool highlight = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Text(k, style: TextStyle(color: highlight ? C.text : C.mute, fontWeight: highlight ? FontWeight.w700 : FontWeight.w600, fontSize: 13))),
          Text(v, style: TextStyle(color: highlight ? C.orange : C.text, fontWeight: FontWeight.w800, fontSize: 13.5)),
        ]),
      );
}

/// Full-screen Interactive Solar Compass (Live Sun Azimuth, Optimal Panel Facing & Heading).
class SolarCompassPage extends StatefulWidget {
  final AppState state;
  const SolarCompassPage({super.key, required this.state});

  @override
  State<SolarCompassPage> createState() => _SolarCompassPageState();
}

class _SolarCompassPageState extends State<SolarCompassPage> {
  StreamSubscription<MagnetometerEvent>? _sub;
  Timer? _tick;
  double _headingDeg = 180.0;
  bool _hasSensor = false;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    try {
      _sub = magnetometerEventStream().listen(
        (e) {
          final deg = (math.atan2(e.y, e.x) * 180 / math.pi + 360) % 360;
          if (mounted) {
            setState(() {
              _hasSensor = true;
              _headingDeg = deg;
            });
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  String _cardinal(double deg) {
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return dirs[((deg + 22.5) ~/ 45) % 8];
  }

  @override
  Widget build(BuildContext context) {
    final site = widget.state.site;
    final pos = solarPosition(_now, site.lat, site.lon);
    final idealFacing = site.lat >= 0 ? 180.0 : 0.0;
    final idealTilt = site.lat.abs().clamp(10.0, 28.0);
    final alignDiff = ((_headingDeg - idealFacing + 540) % 360) - 180;
    final aligned = alignDiff.abs() <= 15;

    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('Solar Alignment Compass', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                Panel(
                  radius: 26,
                  padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
                  child: Column(children: [
                    SizedBox(
                      width: 240,
                      height: 240,
                      child: CustomPaint(
                        painter: _CompassPainter(
                          headingDeg: _headingDeg,
                          sunAzDeg: pos.az,
                          sunUp: pos.alt > 0,
                          idealFacingDeg: idealFacing,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '${_headingDeg.round()}° ${_cardinal(_headingDeg)}',
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Tag(
                      _hasSensor
                          ? (aligned ? 'ALIGNED WITH OPTIMAL ${site.lat >= 0 ? 'TRUE SOUTH' : 'TRUE NORTH'}' : 'ROTATE ${alignDiff > 0 ? 'LEFT' : 'RIGHT'} ${alignDiff.abs().round()}°')
                          : 'DESKTOP / MANUAL COMPASS PREVIEW',
                      aligned ? C.green : C.amber,
                    ),
                    if (!_hasSensor) ...[
                      const SizedBox(height: 10),
                      Slider(
                        min: 0,
                        max: 359,
                        value: _headingDeg.clamp(0, 359),
                        onChanged: (v) => setState(() => _headingDeg = v),
                      ),
                    ],
                  ]),
                ),
                const SizedBox(height: 12),
                StatGrid([
                  StatTile('Sun Azimuth', '${pos.az.toStringAsFixed(1)}° ${_cardinal(pos.az)}', hi: pos.alt > 0),
                  StatTile('Sun Altitude', '${pos.alt.toStringAsFixed(1)}°'),
                  StatTile('Optimal Facing', site.lat >= 0 ? '180° South' : '0° North', hi: true),
                  StatTile('Optimal Tilt', '${idealTilt.toStringAsFixed(1)}°'),
                ]),
                SectionCard(
                  icon: Icons.explore_outlined,
                  iconColor: C.orange,
                  title: 'Site Mounting Guidance',
                  child: Text(
                    'For ${site.city} (${site.lat.toStringAsFixed(2)}° ${site.lat >= 0 ? 'N' : 'S'}), face solar modules toward True ${site.lat >= 0 ? 'South (180°)' : 'North (0°)'} at ${idealTilt.toStringAsFixed(1)}° fixed tilt for maximum annual energy harvest.',
                    style: TextStyle(color: C.mute, fontSize: 13, height: 1.45),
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

class _CompassPainter extends CustomPainter {
  final double headingDeg, sunAzDeg, idealFacingDeg;
  final bool sunUp;
  const _CompassPainter({required this.headingDeg, required this.sunAzDeg, required this.sunUp, required this.idealFacingDeg});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 12;

    canvas.drawCircle(c, r, Paint()..color = C.card2);
    canvas.drawCircle(c, r, Paint()..color = C.line..style = PaintingStyle.stroke..strokeWidth = 2);

    // Degree ticks
    for (var d = 0; d < 360; d += 15) {
      final rad = (d - headingDeg - 90) * math.pi / 180;
      final inner = d % 45 == 0 ? r - 12 : r - 6;
      canvas.drawLine(
        Offset(c.dx + inner * math.cos(rad), c.dy + inner * math.sin(rad)),
        Offset(c.dx + r * math.cos(rad), c.dy + r * math.sin(rad)),
        Paint()..color = d == 0 ? C.red : C.mute.withValues(alpha: .5)..strokeWidth = d % 90 == 0 ? 2.5 : 1.2,
      );
    }

    // Cardinal letters
    const labels = [(0.0, 'N'), (90.0, 'E'), (180.0, 'S'), (270.0, 'W')];
    for (final item in labels) {
      final rad = (item.$1 - headingDeg - 90) * math.pi / 180;
      final pos = Offset(c.dx + (r - 26) * math.cos(rad), c.dy + (r - 26) * math.sin(rad));
      final tp = TextPainter(
        text: TextSpan(
          text: item.$2,
          style: TextStyle(
            color: item.$2 == 'N' ? C.red : (item.$2 == 'S' ? C.green : C.text),
            fontWeight: FontWeight.w800,
            fontSize: 15,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(pos.dx - tp.width / 2, pos.dy - tp.height / 2));
    }

    // Optimal panel facing vector
    final optRad = (idealFacingDeg - headingDeg - 90) * math.pi / 180;
    canvas.drawLine(
      c,
      Offset(c.dx + (r - 44) * math.cos(optRad), c.dy + (r - 44) * math.sin(optRad)),
      Paint()..color = C.green..strokeWidth = 4..strokeCap = StrokeCap.round,
    );

    // Live sun marker
    if (sunUp) {
      final sunRad = (sunAzDeg - headingDeg - 90) * math.pi / 180;
      final sunPos = Offset(c.dx + (r - 36) * math.cos(sunRad), c.dy + (r - 36) * math.sin(sunRad));
      canvas.drawCircle(sunPos, 11, Paint()..color = C.amber.withValues(alpha: .28));
      canvas.drawCircle(sunPos, 6.5, Paint()..color = C.orange);
    }

    // Center hub
    canvas.drawCircle(c, 6, Paint()..color = C.sky);
  }

  @override
  bool shouldRepaint(_CompassPainter o) =>
      o.headingDeg != headingDeg || o.sunAzDeg != sunAzDeg || o.sunUp != sunUp;
}
