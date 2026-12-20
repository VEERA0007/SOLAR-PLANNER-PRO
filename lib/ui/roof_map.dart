import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';
import '../core/estimator_data.dart';
import '../core/roof.dart';
import '../core/roof_osm.dart';
import '../core/roof_solar.dart';
import '../core/store.dart';
import 'animated_solar_icons.dart';
import 'engineering_layout_page.dart';
import 'panel_specs_page.dart';
import 'roof_ai_media_page.dart';
import 'theme.dart';
import 'widgets.dart' show plainField, validateNumText;

/// What the roof map hands back to the Estimator.
class RoofResult {
  final double areaM2;
  final int panels;
  final double kwp;
  final double tiltDeg;
  final int shadedPanels;
  const RoofResult(this.areaM2, this.panels, this.kwp, {this.tiltDeg = 0, this.shadedPanels = 0});
}

enum _Mode { pick, trace, obstacle }

class _UserObstacle {
  final LatLng at;
  final String label;
  final double heightM, radiusM;
  final bool onRoof;
  const _UserObstacle(this.at, this.label, this.heightM, this.radiusM, this.onRoof);
}

/// Buildings that OpenStreetMap does not give a height for are assumed to be two floors.
const double _assumedBuildingM = 6.4;

/// Live location, building auto-select, south facing panels on 6 ft / 8 ft tables and a sun based shadow check.
class RoofMapPage extends StatefulWidget {
  final AppState state;
  final PanelModel panel;
  const RoofMapPage({super.key, required this.state, required this.panel});
  @override
  State<RoofMapPage> createState() => _RoofMapPageState();
}

class _RoofMapPageState extends State<RoofMapPage> {
  final map = MapController();
  final _mapBoundaryKey = GlobalKey();
  bool mapReady = false;
  StreamSubscription<Position>? _sub;
  LatLng? me;
  double accuracy = 0;
  String gpsMsg = '';

  // roof outline
  List<LatLng> points = [];
  bool closed = false;
  _Mode mode = _Mode.pick;

  // OpenStreetMap
  OsmScene? scene;
  bool loading = false;
  String sceneMsg = '';
  OsmBuilding? target;
  bool roofHeightAssumed = true;
  final ignored = <int>{};
  final heights = <int, double>{};
  final extra = <_UserObstacle>[];

  // settings
  final front = TextEditingController(text: '6');
  final back = TextEditingController(text: '8');
  final roofH = TextEditingController(text: _assumedBuildingM.toStringAsFixed(1));
  final gap = TextEditingController(text: '25');
  final setback = TextEditingController(text: '500');
  EngineeringLayoutConfig engConfig = const EngineeringLayoutConfig();
  int orient = 0;
  int dayIdx = 0;
  double hour = 12;
  bool settings = false;

  // results
  RoofProjection? proj;
  List<Pt> roofLocal = const [];
  SouthLayout? layout;
  List<Obstacle> obstacles = const [];
  ShadeReport? report;
  List<double> frac = const [];
  List<List<LatLng>> shadows = const [];
  SunVec? sunNow;

  double _n(TextEditingController c, double d) => double.tryParse(c.text.trim()) ?? d;
  double get _roofHm => _n(roofH, _assumedBuildingM);
  double get _lat => points.isNotEmpty ? points.first.latitude : widget.state.site.lat;

  @override
  void initState() {
    super.initState();
    _startGps();
  }

  @override
  void dispose() {
    _sub?.cancel();
    for (final c in [front, back, roofH, gap, setback]) {
      c.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------------ live location

  Future<void> _startGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) setState(() => gpsMsg = 'Turn on GPS to see your position on the map.');
        _autoSelect(LatLng(widget.state.site.lat, widget.state.site.lon));
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (mounted) setState(() => gpsMsg = 'Location permission is off. Allow it in the phone Settings to see your position.');
        _autoSelect(LatLng(widget.state.site.lat, widget.state.site.lon));
        return;
      }
      final first = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best)).timeout(const Duration(seconds: 15));
      _onPos(first, firstFix: true);
      _sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 2)).listen((p) => _onPos(p));
    } catch (_) {
      if (mounted) setState(() => gpsMsg = 'Could not read your location. Check GPS and tap the location button.');
      _autoSelect(LatLng(widget.state.site.lat, widget.state.site.lon));
    }
  }

  void _onPos(Position p, {bool firstFix = false}) {
    if (!mounted) return;
    final at = LatLng(p.latitude, p.longitude);
    setState(() {
      me = at;
      accuracy = p.accuracy;
      gpsMsg = p.accuracy > 30 ? 'GPS is only accurate to about ${p.accuracy.round()} m. Go under open sky, or tap the right building.' : '';
    });
    if (firstFix) {
      _moveTo(at, 20);
      _autoSelect(at);
    }
  }

  void _moveTo(LatLng at, double zoom) {
    if (!mapReady) return;
    try {
      map.move(at, zoom);
    } catch (_) {}
  }

  void _fitRoof() {
    if (!mapReady || points.length < 3) return;
    try {
      map.fitCamera(CameraFit.bounds(bounds: LatLngBounds.fromPoints(points), padding: const EdgeInsets.fromLTRB(40, 90, 40, 40), maxZoom: 21));
    } catch (_) {}
  }

  // ------------------------------------------------------------------ OpenStreetMap

  Future<void> _autoSelect(LatLng at) async {
    if (loading) return;
    setState(() {
      loading = true;
      sceneMsg = 'Looking for your building on OpenStreetMap...';
    });
    final sc = await fetchOsmScene(at.latitude, at.longitude);
    if (!mounted) return;
    if (sc == null) {
      setState(() {
        loading = false;
        mode = _Mode.trace;
        sceneMsg = 'Could not reach OpenStreetMap (check the internet). You can still tap the roof corners yourself.';
      });
      return;
    }
    scene = sc;
    final b = pickBuilding(sc, at.latitude, at.longitude);
    if (b == null) {
      setState(() {
        loading = false;
        mode = _Mode.trace;
        sceneMsg = sc.buildings.isEmpty ? 'No building is mapped here in OpenStreetMap. Tap the roof corners to trace it.' : 'No building within 25 m of this point. Tap a building outline, or trace the roof by hand.';
        if (sc.buildings.isNotEmpty) mode = _Mode.pick;
      });
      _recompute();
      return;
    }
    setState(() => loading = false);
    _setTarget(b);
  }

  void _setTarget(OsmBuilding b) {
    final h = heights[b.id] ?? b.heightM;
    setState(() {
      target = b;
      points = [for (final r in b.ring) LatLng(r.$1, r.$2)];
      closed = true;
      roofHeightAssumed = h == null;
      roofH.text = (h ?? _assumedBuildingM).toStringAsFixed(1);
      sceneMsg = '';
      _recompute();
    });
    _fitRoof();
  }

  OsmBuilding? _buildingAt(LatLng p) {
    final sc = scene;
    if (sc == null) return null;
    final pr = RoofProjection(p.latitude, p.longitude);
    OsmBuilding? best;
    var bestA = double.infinity;
    for (final b in sc.buildings) {
      final poly = [for (final r in b.ring) pr.toLocal(r.$1, r.$2)];
      if (pointInPolygon(const Pt(0, 0), poly)) {
        final a = polygonArea(poly);
        if (a < bestA) {
          bestA = a;
          best = b;
        }
      }
    }
    return best;
  }

  // ------------------------------------------------------------------ calculation

  List<Obstacle> _buildObstacles(RoofProjection pr, double roofHm) {
    final out = <Obstacle>[];
    final sc = scene;
    if (sc != null) {
      final centre = Pt(roofLocal.fold<double>(0, (a, p) => a + p.x) / roofLocal.length, roofLocal.fold<double>(0, (a, p) => a + p.y) / roofLocal.length);
      for (final b in sc.buildings) {
        if (b.id == target?.id || ignored.contains(b.id)) continue;
        final poly = [for (final r in b.ring) pr.toLocal(r.$1, r.$2)];
        if (pointInPolygon(centre, poly)) continue; // the building the panels are on
        out.add(Obstacle(poly, 0, heights[b.id] ?? b.heightM ?? _assumedBuildingM, b.name.isEmpty ? 'Building' : b.name));
      }
      for (final t in sc.trees) {
        out.add(Obstacle(circlePolygon(pr.toLocal(t.lat, t.lon), 2.0), 0, t.heightM ?? 6.0, 'Tree'));
      }
    }
    for (final o in extra) {
      final base = o.onRoof ? roofHm : 0.0;
      out.add(Obstacle(circlePolygon(pr.toLocal(o.at.latitude, o.at.longitude), o.radiusM), base, base + o.heightM, o.label));
    }
    return out;
  }

  void _recompute() {
    if (!closed || points.length < 3) {
      proj = null;
      layout = null;
      obstacles = const [];
      report = null;
      frac = const [];
      shadows = const [];
      return;
    }
    final pr = RoofProjection(points.first.latitude, points.first.longitude);
    proj = pr;
    roofLocal = [for (final p in points) pr.toLocal(p.latitude, p.longitude)];
    final backText = back.text.trim();
    obstacles = _buildObstacles(pr, _roofHm);
    final roofObsPolys = [
      for (final o in extra)
        if (o.onRoof) circlePolygon(pr.toLocal(o.at.latitude, o.at.longitude), o.radiusM),
    ];
    final l = layoutSouthFacing(
      roofLocal,
      longMm: widget.panel.lengthMm,
      shortMm: widget.panel.widthMm,
      latDeg: _lat,
      frontFt: _n(front, 6),
      backFt: backText.isEmpty ? null : double.tryParse(backText),
      orientation: orient,
      gapMm: _n(gap, engConfig.panelGapMm),
      setbackMm: _n(setback, engConfig.setbackMm),
      interRowGapMm: engConfig.interRowGapMm,
      fabricationClearanceMm: engConfig.fabricationClearanceMm,
      walkwayWidthMm: engConfig.walkwayWidthMm,
      walkwayEveryNRows: engConfig.walkwayEveryNRows,
      obstacleClearanceMm: engConfig.obstacleClearanceMm,
      roofObstaclePolys: roofObsPolys,
    );
    layout = l;
    report = designHoursReport(l.cells, _roofHm, _lat, kDesignDays[dayIdx], obstacles);
    _reshade();
  }

  LatLng _ll(Pt p) {
    final r = proj!.toLatLon(p);
    return LatLng(r.$1, r.$2);
  }

  bool _nearRoof(List<Pt> poly) {
    var rx0 = double.infinity, ry0 = double.infinity, rx1 = -double.infinity, ry1 = -double.infinity;
    for (final p in roofLocal) {
      rx0 = rx0 < p.x ? rx0 : p.x;
      ry0 = ry0 < p.y ? ry0 : p.y;
      rx1 = rx1 > p.x ? rx1 : p.x;
      ry1 = ry1 > p.y ? ry1 : p.y;
    }
    var x0 = double.infinity, y0 = double.infinity, x1 = -double.infinity, y1 = -double.infinity;
    for (final p in poly) {
      x0 = x0 < p.x ? x0 : p.x;
      y0 = y0 < p.y ? y0 : p.y;
      x1 = x1 > p.x ? x1 : p.x;
      y1 = y1 > p.y ? y1 : p.y;
    }
    return x1 >= rx0 - 2 && x0 <= rx1 + 2 && y1 >= ry0 - 2 && y0 <= ry1 + 2;
  }

  void _reshade() {
    final l = layout;
    if (l == null || proj == null) return;
    final sun = sunAtSolarHour(_lat, kDesignDays[dayIdx].dayOfYear, hour);
    sunNow = sun;
    frac = [for (final c in l.cells) cellShadeFraction(c, _roofHm, sun, obstacles)];
    final polys = [...obstacleShadows(obstacles, _roofHm, sun), ...panelShadows(l.cells, sun)];
    shadows = [
      for (final poly in polys)
        if (_nearRoof(poly)) [for (final q in poly) _ll(q)],
    ];
  }

  // ------------------------------------------------------------------ taps

  void _onTap(LatLng p) {
    switch (mode) {
      case _Mode.trace:
        if (closed) return;
        setState(() => points.add(p));
        break;
      case _Mode.pick:
        final b = _buildingAt(p);
        if (b == null) {
          setState(() => sceneMsg = scene == null ? 'Building outlines are still loading.' : 'No building outline here. Use Trace to tap the roof corners yourself.');
        } else {
          _buildingSheet(b);
        }
        break;
      case _Mode.obstacle:
        _addObstacle(p);
        break;
    }
  }

  Future<void> _buildingSheet(OsmBuilding b) async {
    final isTarget = b.id == target?.id;
    final h = heights[b.id] ?? b.heightM;
    final act = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(b.name.isEmpty ? 'Building' : b.name, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(h == null ? 'Height not in OpenStreetMap (assumed ${_assumedBuildingM.toStringAsFixed(1)} m)' : 'Height ${h.toStringAsFixed(1)} m'),
          ),
          if (!isTarget) ListTile(leading: const Icon(Icons.solar_power_outlined), title: const Text('Put panels on this roof'), onTap: () => Navigator.pop(ctx, 'roof')),
          ListTile(leading: const Icon(Icons.height), title: const Text('Set the real height'), onTap: () => Navigator.pop(ctx, 'height')),
          if (!isTarget) ListTile(leading: const Icon(Icons.visibility_off_outlined), title: const Text('Ignore this building (no shade from it)'), onTap: () => Navigator.pop(ctx, 'ignore')),
        ]),
      ),
    );
    if (!mounted || act == null) return;
    if (act == 'roof') {
      ignored.remove(b.id);
      _setTarget(b);
    } else if (act == 'ignore') {
      setState(() {
        ignored.add(b.id);
        _recompute();
      });
    } else if (act == 'height') {
      final v = await _askNumber('Height of this building (m)', h ?? _assumedBuildingM);
      if (v == null || !mounted) return;
      heights[b.id] = v;
      if (isTarget) {
        roofH.text = v.toStringAsFixed(1);
        roofHeightAssumed = false;
      }
      setState(_recompute);
    }
  }

  Future<double?> _askNumber(String title, double initial) async {
    final c = TextEditingController(text: initial > 0 ? initial.toStringAsFixed(1) : '');
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final err = validateNumText(c.text, min: 0.5, max: 150, allowZero: false, required: true);
          return AlertDialog(
            title: Text(title),
            content: TextField(
              controller: c,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setD(() {}),
              decoration: plainField(error: err).copyWith(hintText: 'Enter height in metres'),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                onPressed: err != null ? null : () => Navigator.pop(ctx, double.parse(c.text.trim())),
                child: const Text('OK'),
              ),
            ],
          );
        },
      ),
    );
    c.dispose();
    return v;
  }

  Future<void> _addObstacle(LatLng p) async {
    // tapping an existing marker removes it
    for (final o in extra) {
      if (const Distance().as(LengthUnit.Meter, o.at, p) < 2.5) {
        final del = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Remove ${o.label}?'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')), TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove'))],
          ),
        );
        if (del == true && mounted) {
          setState(() {
            extra.remove(o);
            _recompute();
          });
        }
        return;
      }
    }
    final height = TextEditingController();
    final radius = TextEditingController();
    var label = 'Water tank';
    final onRoof = closed && roofLocal.length >= 3 && proj != null && pointInPolygon(proj!.toLocal(p.latitude, p.longitude), roofLocal);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final hErr = validateNumText(height.text, min: 0.2, max: 80, allowZero: false, required: true);
          final rErr = validateNumText(radius.text, min: 0.1, max: 30, allowZero: false, required: true);
          return AlertDialog(
            title: Text(onRoof ? 'Obstacle on the roof' : 'Obstacle on the ground'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, children: [
                for (final l in const ['Water tank', 'Tree', 'Pole / mast', 'Wall', 'Other'])
                  ChoiceChip(
                    label: Text(l),
                    selected: label == l,
                    onSelected: (_) => setD(() {
                      label = l;
                      height.text = switch (l) { 'Tree' => '6', 'Pole / mast' => '6', 'Wall' => '2', _ => '1.5' };
                      radius.text = switch (l) { 'Tree' => '2', 'Pole / mast' => '0.2', 'Wall' => '1', _ => '0.6' };
                    }),
                  ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: height,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setD(() {}),
                decoration: plainField(error: hErr).copyWith(labelText: onRoof ? 'Height above roof (m)' : 'Height above ground (m)', hintText: 'e.g. 1.5'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: radius,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setD(() {}),
                decoration: plainField(error: rErr).copyWith(labelText: 'Half width (m)', hintText: 'e.g. 0.6'),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: (hErr != null || rErr != null) ? null : () => Navigator.pop(ctx, true),
                child: const Text('Add'),
              ),
            ],
          );
        },
      ),
    );
    final h = double.tryParse(height.text.trim());
    final r = double.tryParse(radius.text.trim());
    height.dispose();
    radius.dispose();
    if (ok != true || h == null || r == null || h <= 0 || r <= 0 || !mounted) return;
    setState(() {
      extra.add(_UserObstacle(p, label, h, r, onRoof));
      _recompute();
    });
  }

  Future<void> _openEngineeringSettings() async {
    final res = await Navigator.of(context).push<EngineeringLayoutConfig>(
      MaterialPageRoute(
        builder: (_) => EngineeringLayoutSettingsPage(
          initial: engConfig.copyWith(
            panelGapMm: _n(gap, engConfig.panelGapMm),
            setbackMm: _n(setback, engConfig.setbackMm),
          ),
        ),
      ),
    );
    if (res == null || !mounted) return;
    setState(() {
      engConfig = res;
      gap.text = res.panelGapMm.round().toString();
      setback.text = res.setbackMm.round().toString();
      _recompute();
    });
  }

  Future<void> _openAiSurvey() async {
    final area = closed && roofLocal.length >= 3 ? polygonArea(roofLocal) : 0.0;
    final res = await Navigator.of(context).push<RoofAiSurveyResult>(
      MaterialPageRoute(builder: (_) => RoofAiMediaPage(state: widget.state, roofAreaM2: area)),
    );
    if (res == null || !mounted) return;
    setState(() {
      front.text = res.recommendedSouthLegFt.toStringAsFixed(1);
      back.text = res.recommendedNorthLegFt.toStringAsFixed(1);
      final center = points.isNotEmpty
          ? LatLng(
              points.fold<double>(0, (a, p) => a + p.latitude) / points.length,
              points.fold<double>(0, (a, p) => a + p.longitude) / points.length,
            )
          : LatLng(widget.state.site.lat, widget.state.site.lon);
      for (var i = 0; i < res.obstacles.length; i++) {
        final o = res.obstacles[i];
        final dLat = o.direction.toLowerCase().contains('north') ? 0.000025 : (o.direction.toLowerCase().contains('south') ? -0.000025 : 0.000012 * (i + 1));
        final dLon = o.direction.toLowerCase().contains('east') ? 0.000025 : (o.direction.toLowerCase().contains('west') ? -0.000025 : 0.000012 * (i + 1));
        extra.add(_UserObstacle(LatLng(center.latitude + dLat, center.longitude + dLon), o.label, o.heightM, o.radiusM, true));
      }
      _recompute();
    });
    toast(context, 'Applied AI survey: ${res.recommendedSouthLegFt.toStringAsFixed(1)}×${res.recommendedNorthLegFt.toStringAsFixed(1)} ft & ${res.obstacles.length} obstacle(s).');
  }

  // ------------------------------------------------------------------ export
  Future<void> _export(SouthLayout l) async {
    final dxf = southDxf(roofLocal, l, obstacles);
    await Share.shareXFiles([XFile.fromData(utf8.encode(dxf), mimeType: 'application/dxf', name: 'roof_layout.dxf')], fileNameOverrides: ['roof_layout.dxf']);
  }

  // ------------------------------------------------------------------ UI

  Color _panelColor(double f, bool sunUp) {
    if (!sunUp) return const Color(0xFF64748B);
    if (f <= 0) return const Color(0xFF22C55E);
    if (f < .5) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  String _hourText(double h) {
    final hh = h.floor(), mm = ((h - hh) * 60).round();
    return '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final l = layout;
    final sun = sunNow;
    final sunUp = sun?.up ?? false;
    final count = l?.panelCount ?? 0;
    final kwp = count * widget.panel.wp / 1000;
    final area = closed && roofLocal.length >= 3 ? polygonArea(roofLocal) : 0.0;
    final rep = report;
    final scn = scene;
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.bg,
        title: const Text('Rooftop layout', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        actions: [
          IconButton(
            tooltip: 'AI Roof Photo Analyzer',
            onPressed: _openAiSurvey,
            icon: Icon(Icons.auto_awesome, color: C.purple),
          ),
          IconButton(
            tooltip: '6-Parameter Engineering Layout',
            onPressed: _openEngineeringSettings,
            icon: Icon(Icons.tune, color: C.sky),
          ),
          IconButton(
            tooltip: 'My location',
            onPressed: () {
              if (me != null) {
                _moveTo(me!, 20);
                _autoSelect(me!);
              } else {
                _startGps();
              }
            },
            icon: AnimatedSolarIcon(kind: SolarIconKind.mapGps, dark: C.dark, active: me != null, size: 28),
          ),
          IconButton(
            tooltip: 'Undo',
            onPressed: points.isEmpty
                ? null
                : () => setState(() {
                      if (closed && target != null) {
                        points = [];
                        target = null;
                        closed = false;
                      } else {
                        points.removeLast();
                        closed = false;
                      }
                      _recompute();
                    }),
            icon: AnimatedSolarIcon(kind: SolarIconKind.mapUndo, dark: C.dark, active: points.isNotEmpty, size: 28),
          ),
          IconButton(
            tooltip: 'Clear',
            onPressed: points.isEmpty && extra.isEmpty
                ? null
                : () => setState(() {
                      points = [];
                      closed = false;
                      target = null;
                      extra.clear();
                      _recompute();
                    }),
            icon: AnimatedSolarIcon(kind: SolarIconKind.mapClear, dark: C.dark, active: points.isNotEmpty || extra.isNotEmpty, size: 28),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: Stack(children: [
            RepaintBoundary(
              key: _mapBoundaryKey,
              child: FlutterMap(
              mapController: map,
              options: MapOptions(
                initialCenter: LatLng(s.site.lat, s.site.lon),
                initialZoom: 19,
                maxZoom: 21,
                minZoom: 3,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all,
                  scrollWheelVelocity: 0.008,
                ),
                onMapReady: () {
                  mapReady = true;
                  if (me != null) _moveTo(me!, 20);
                },
                onTap: (_, p) => _onTap(p),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
                  userAgentPackageName: 'com.gensolar.solar_planner_pro',
                  maxNativeZoom: 19,
                  maxZoom: 21,
                ),
                // neighbouring buildings from OpenStreetMap
                if (scn != null)
                  PolygonLayer(polygons: [
                    for (final b in scn.buildings)
                      if (b.id != target?.id)
                        Polygon(
                          points: [for (final r in b.ring) LatLng(r.$1, r.$2)],
                          color: ignored.contains(b.id) ? Colors.transparent : Colors.white.withValues(alpha: .10),
                          borderColor: Colors.white.withValues(alpha: ignored.contains(b.id) ? .25 : .7),
                          borderStrokeWidth: 1.2,
                          isFilled: true,
                        ),
                  ]),
                // chosen roof
                if (points.length >= 2) PolygonLayer(polygons: [Polygon(points: points, color: C.orange.withValues(alpha: closed ? .18 : .08), borderColor: C.orange, borderStrokeWidth: 3, isFilled: true)]),
                // shadows
                if (shadows.isNotEmpty) PolygonLayer(polygons: [for (final p in shadows) Polygon(points: p, color: Colors.black.withValues(alpha: .38), isFilled: true)]),
                // panels: green when clear, amber/red when shaded at the chosen time
                if (l != null && proj != null)
                  PolygonLayer(polygons: [
                    for (var i = 0; i < l.cells.length; i++)
                      Polygon(
                        points: [for (final q in l.cells[i].plan) _ll(q)],
                        color: _panelColor(i < frac.length ? frac[i] : 0, sunUp).withValues(alpha: .85),
                        borderColor: Colors.white,
                        borderStrokeWidth: 1,
                        isFilled: true,
                      ),
                  ]),
                // low (south) edge of every table
                if (l != null && proj != null)
                  PolylineLayer(polylines: [
                    for (final c in l.cells) Polyline(points: [_ll(Pt(c.x0, c.yLow)), _ll(Pt(c.x1, c.yLow))], color: Colors.white, strokeWidth: 3),
                  ]),
                // live location
                if (me != null)
                  CircleLayer(circles: [CircleMarker(point: me!, radius: accuracy.clamp(3.0, 80.0).toDouble(), useRadiusInMeter: true, color: const Color(0xFF3B82F6).withValues(alpha: .18), borderColor: const Color(0xFF3B82F6).withValues(alpha: .5), borderStrokeWidth: 1)]),
                MarkerLayer(markers: [
                  if (me != null)
                    Marker(
                      point: me!,
                      width: 26,
                      height: 26,
                      child: Container(decoration: BoxDecoration(color: const Color(0xFF3B82F6), shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3), boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6)])),
                    ),
                  for (final o in extra)
                    Marker(point: o.at, width: 30, height: 30, child: Container(alignment: Alignment.center, decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), shape: BoxShape.circle, border: Border.all(color: C.amber, width: 2)), child: Icon(o.label == 'Tree' ? Icons.park : Icons.warning_amber_rounded, size: 16, color: C.amber))),
                  if (!closed)
                    for (var i = 0; i < points.length; i++)
                      Marker(point: points[i], width: 26, height: 26, child: Container(alignment: Alignment.center, decoration: BoxDecoration(color: C.green, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)), child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)))),
                ]),
                const RichAttributionWidget(attributions: [
                  TextSourceAttribution('Imagery: Esri, Maxar, Earthstar Geographics'),
                  TextSourceAttribution('Buildings: © OpenStreetMap contributors'),
                ]),
              ],
            )),
            Positioned(
              left: 10,
              right: 10,
              top: 10,
              child: _banner(),
            ),
          ]),
        ),
        _bottom(l, rep, sun, sunUp, count, kwp, area),
      ]),
    );
  }

  Widget _banner() {
    String text;
    if (loading) {
      text = sceneMsg;
    } else if (sceneMsg.isNotEmpty) {
      text = sceneMsg;
    } else if (gpsMsg.isNotEmpty) {
      text = gpsMsg;
    } else if (closed) {
      text = target != null ? 'Roof selected${target!.name.isNotEmpty ? ': ${target!.name}' : ''}. Tap another building to change it.' : 'Roof closed. Adjust below, then apply.';
    } else if (mode == _Mode.trace) {
      text = points.isEmpty ? 'Tap each corner of the roof to trace the building.' : '${points.length} corner${points.length == 1 ? '' : 's'} placed. ${points.length < 3 ? 'Need at least 3.' : 'Tap more corners or Close shape.'}';
    } else if (mode == _Mode.obstacle) {
      text = 'Tap the map to add a tank, tree, pole or wall that can cast shade. Tap an added one to remove it.';
    } else {
      text = 'Tap a building outline to put the panels on its roof.';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        if (loading) const Padding(padding: EdgeInsets.only(right: 10), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
        Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13))),
      ]),
    );
  }

  Widget _legendDot(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 11, height: 11, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 4),
        Text(t, style: TextStyle(color: C.mute, fontSize: 11.5)),
        const SizedBox(width: 10),
      ]);

  Widget _field(TextEditingController c, String label, {String? hint, double? min, double? max, bool allowZero = true}) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(_recompute),
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              errorText: validateNumText(c.text, min: min, max: max, allowZero: allowZero),
              isDense: true,
            ),
          ),
        ),
      );

  Widget _bottom(SouthLayout? l, ShadeReport? rep, SunVec? sun, bool sunUp, int count, double kwp, double area) {
    final maxH = MediaQuery.of(context).size.height * .5;
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxH),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(color: C.card, border: Border(top: BorderSide(color: C.line))),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              for (final item in const [
                (_Mode.pick, SolarIconKind.mapPick, 'Pick Roof'),
                (_Mode.trace, SolarIconKind.mapTrace, 'Trace'),
                (_Mode.obstacle, SolarIconKind.mapObstacle, 'Obstacle'),
              ]) ...[
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() {
                      mode = item.$1;
                      sceneMsg = '';
                      if (mode == _Mode.trace && closed) {
                        points = [];
                        closed = false;
                        target = null;
                        _recompute();
                      }
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                      decoration: BoxDecoration(
                        color: mode == item.$1 ? C.orange.withValues(alpha: C.dark ? .22 : .14) : C.card2,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: mode == item.$1 ? C.orange : C.line,
                          width: mode == item.$1 ? 1.6 : 1.0,
                        ),
                      ),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        AnimatedSolarIcon(kind: item.$2, dark: C.dark, active: mode == item.$1, size: 26),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            item.$3,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: mode == item.$1 ? FontWeight.w800 : FontWeight.w600,
                              fontSize: 12.5,
                              color: mode == item.$1 ? C.orange : C.text,
                            ),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
                if (item.$1 != _Mode.obstacle) const SizedBox(width: 8),
              ],
            ]),
            const SizedBox(height: 8),
            if (!closed)
              FilledButton(
                onPressed: points.length >= 3
                    ? () => setState(() {
                          closed = true;
                          target = null;
                          roofHeightAssumed = true;
                          _recompute();
                        })
                    : null,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), backgroundColor: C.green),
                child: const Text('Close shape & calculate', style: TextStyle(fontWeight: FontWeight.w800)),
              )
            else if (l != null) ...[
              // sun controls
              Row(children: [
                for (var i = 0; i < kDesignDays.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(kDesignDays[i].label),
                      selected: dayIdx == i,
                      onSelected: (_) => setState(() {
                        dayIdx = i;
                        _recompute();
                      }),
                    ),
                  ),
                Expanded(child: Text(sun == null ? '' : (sunUp ? 'Sun ${sun.alt.round()}° high' : 'Sun is down'), textAlign: TextAlign.right, style: TextStyle(color: C.mute, fontSize: 12.5))),
              ]),
              Row(children: [
                Text(_hourText(hour), style: const TextStyle(fontWeight: FontWeight.w800)),
                Expanded(
                  child: Slider(
                    min: 6,
                    max: 18,
                    divisions: 24,
                    value: hour,
                    onChanged: (v) => setState(() {
                      hour = v;
                      _reshade();
                    }),
                  ),
                ),
                Text('solar time', style: TextStyle(color: C.mute, fontSize: 11.5)),
              ]),
              Wrap(children: [_legendDot(const Color(0xFF22C55E), 'No shadow'), _legendDot(const Color(0xFFF59E0B), 'Part shaded'), _legendDot(const Color(0xFFEF4444), 'Mostly shaded'), _legendDot(Colors.black54, 'Shadow')]),
              const SizedBox(height: 6),
              Text('Enclosed area ${area.toStringAsFixed(1)} m² (${(area * 10.7639).round()} sq ft)${roofHeightAssumed ? ' · roof height assumed ${_roofHm.toStringAsFixed(1)} m' : ' · roof height ${_roofHm.toStringAsFixed(1)} m'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              Text(
                count == 0
                    ? 'No panels fit with these settings. Reduce the setback or the spacing.'
                    : 'Fits $count × ${widget.panel.wp} W (${kwp.toStringAsFixed(2)} kWp), ${l.landscape ? 'landscape 2 high' : 'portrait'}, facing ${_lat >= 0 ? 'south' : 'north'}',
                style: TextStyle(color: count == 0 ? C.amber : C.green, fontWeight: FontWeight.w800),
              ),
              if (count > 0)
                Text(
                  'Tilt ${l.structure.tiltDeg.toStringAsFixed(1)}° · legs ${_n(front, 6).toStringAsFixed(1)} ft ${_lat >= 0 ? 'south' : 'north'} / ${l.structure.backFt.toStringAsFixed(1)} ft ${_lat >= 0 ? 'north' : 'south'} · row gap ${(l.rowPitchM - l.structure.planDepthM).toStringAsFixed(2)} m',
                  style: TextStyle(color: C.mute, fontSize: 12),
                ),
              if (rep != null && count > 0)
                Text(
                  rep.shadedSomeHour == 0
                      ? 'Shade check 9:00 to 15:00 on ${kDesignDays[dayIdx].label}: no panel is shaded.'
                      : 'Shade check 9:00 to 15:00 on ${kDesignDays[dayIdx].label}: ${rep.shadedSomeHour} of ${rep.total} panels get shade at some hour, ${rep.clearAllDay} stay clear.',
                  style: TextStyle(color: rep.shadedSomeHour == 0 ? C.green : C.amber, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              Wrap(spacing: 8, children: [
                TextButton(onPressed: () => setState(() => settings = !settings), child: Text(settings ? 'Hide structure settings' : 'Structure & spacing', style: const TextStyle(fontWeight: FontWeight.w800))),
                TextButton.icon(
                  onPressed: _openEngineeringSettings,
                  icon: const Icon(Icons.tune, size: 16),
                  label: const Text('Engineering Clearances', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
                TextButton.icon(
                  onPressed: _openAiSurvey,
                  icon: Icon(Icons.auto_awesome, size: 16, color: C.purple),
                  label: Text('AI Photo Survey', style: TextStyle(fontWeight: FontWeight.w800, color: C.purple)),
                ),
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push<PanelMatrixResult>(
                    MaterialPageRoute(builder: (_) => PanelSpecsPage(initialWp: widget.panel.wp, initialAreaM2: area > 0 ? area : null)),
                  ),
                  icon: Icon(Icons.grid_view_outlined, size: 16, color: C.sky),
                  label: Text('Panel Matrix', style: TextStyle(fontWeight: FontWeight.w800, color: C.sky)),
                ),
              ]),
              if (settings) ...[
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [_field(front, 'South leg (ft)', min: 1, max: 20, allowZero: false), _field(back, 'North leg (ft)', hint: 'auto', min: 1, max: 25, allowZero: false), _field(roofH, 'Roof height (m)', min: 0, max: 100, allowZero: true)]),
                const SizedBox(height: 8),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [_field(gap, 'Panel gap (mm)', min: 0, max: 500, allowZero: true), _field(setback, 'Setback (mm)', min: 0, max: 1500, allowZero: true)]),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  for (final o in const [(0, 'Auto'), (1, 'Portrait'), (2, 'Landscape')])
                    ChoiceChip(
                      label: Text(o.$2),
                      selected: orient == o.$1,
                      onSelected: (_) => setState(() {
                        orient = o.$1;
                        _recompute();
                      }),
                    ),
                  ActionChip(
                    label: const Text('North leg from latitude'),
                    onPressed: () => setState(() {
                      back.text = backLegForLatitude(_lat, _n(front, 6), l.structure.slopeM).toStringAsFixed(1);
                      _recompute();
                    }),
                  ),
                ]),
                const SizedBox(height: 4),
                Text(
                  'Heights missing in OpenStreetMap are assumed (2 floors = ${_assumedBuildingM.toStringAsFixed(1)} m). Set the real height by tapping a building in Pick mode, or add tanks, trees and poles in Obstacle mode.',
                  style: TextStyle(color: C.mute, fontSize: 11.5),
                ),
                const SizedBox(height: 6),
              ],
              Row(children: [
                Expanded(child: OutlinedButton.icon(onPressed: count == 0 ? null : () => _export(l), icon: AnimatedSolarIcon(kind: SolarIconKind.mapExport, dark: C.dark, active: count > 0, size: 22), label: const Text('Export DXF', style: TextStyle(fontWeight: FontWeight.w800)), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)))),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: count == 0
                        ? null
                        : () async {
                            try {
                              final ro = _mapBoundaryKey.currentContext?.findRenderObject();
                              if (ro is RenderRepaintBoundary) {
                                final img = await ro.toImage(pixelRatio: 1.5);
                                final bd = await img.toByteData(format: ui.ImageByteFormat.png);
                                if (bd != null) {
                                  widget.state.lastRoofMapB64 = base64Encode(bd.buffer.asUint8List());
                                }
                              }
                            } catch (_) {}
                            if (!context.mounted) return;
                            Navigator.pop(
                              context,
                              RoofResult(area, count, kwp, tiltDeg: l.structure.tiltDeg, shadedPanels: rep?.shadedSomeHour ?? 0),
                            );
                          },
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), backgroundColor: C.orange),
                    child: Text('Apply $count panels (${kwp.toStringAsFixed(2)} kW)', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}
