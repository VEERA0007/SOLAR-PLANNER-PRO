import 'dart:convert';
import 'dart:math' as math;
import 'roof.dart';

// Pure Dart (no Flutter) so every rule here can be unit tested.
//
// Plane used everywhere: metres, +x = East, +y = North, z = height above the roof surface
// unless a name says "Abs" (height above the ground).

const double ftToM = 0.3048;
const double _d2r = math.pi / 180;

// ======================================================================= sun

/// Sun direction. [az] is degrees clockwise from north, [alt] degrees above the horizon.
class SunVec {
  final double alt, az;
  const SunVec(this.alt, this.az);
  bool get up => alt > 1;
  double get ux => math.sin(az * _d2r); // unit step towards the sun, East
  double get uy => math.cos(az * _d2r); // unit step towards the sun, North
}

/// Sun for a day of the year and a solar hour (12 = solar noon). No time zone needed.
SunVec sunAtSolarHour(double latDeg, int dayOfYear, double solarHour) {
  final decl = 23.44 * _d2r * math.sin(2 * math.pi * (284 + dayOfYear) / 365);
  final phi = latDeg * _d2r;
  final h = (solarHour - 12) * 15 * _d2r;
  final sinAlt = math.sin(phi) * math.sin(decl) + math.cos(phi) * math.cos(decl) * math.cos(h);
  final alt = math.asin(sinAlt.clamp(-1.0, 1.0));
  final az = math.atan2(math.sin(h), math.cos(h) * math.sin(phi) - math.tan(decl) * math.cos(phi)) + math.pi;
  return SunVec(alt / _d2r, (((az / _d2r) % 360) + 360) % 360);
}

class DesignDay {
  final String label;
  final int dayOfYear;
  const DesignDay(this.label, this.dayOfYear);
}

const List<DesignDay> kDesignDays = [DesignDay('21 Dec', 355), DesignDay('21 Mar', 80), DesignDay('21 Jun', 172)];

/// The day with the lowest sun for the site: the one that sets the row spacing.
DesignDay criticalDay(double latDeg) => latDeg >= 0 ? kDesignDays[0] : kDesignDays[2];

// ================================================================= structure

/// A mounting table. The low leg is on the side the panels face (south in India), the high leg behind.
class Structure {
  final double frontFt, backFt; // leg heights above the roof
  final double slopeM; // length of the panel surface along the slope
  const Structure({required this.frontFt, required this.backFt, required this.slopeM});
  double get riseM => math.max(0.0, (backFt - frontFt) * ftToM);
  double get tiltRad => math.asin((riseM / slopeM).clamp(0.0, 0.99));
  double get tiltDeg => tiltRad / _d2r;
  double get planDepthM => slopeM * math.cos(tiltRad);
}

/// Back leg height (ft) that gives a tilt close to the latitude, kept between 10 and 25 degrees.
double backLegForLatitude(double latDeg, double frontFt, double slopeM) {
  final tilt = latDeg.abs().clamp(10.0, 25.0) * _d2r;
  return frontFt + slopeM * math.sin(tilt) / ftToM;
}

/// Distance between the low edges of two rows so the front row does not shade the next one
/// between 9:00 and 15:00 solar time on the lowest-sun day.
double rowPitchM(Structure st, double latDeg) {
  final depth = st.planDepthM;
  final sun = sunAtSolarHour(latDeg, criticalDay(latDeg).dayOfYear, 9);
  if (sun.alt < 3 || st.riseM <= 0) return depth + 0.3;
  final towardEquator = latDeg >= 0 ? 180.0 : 0.0;
  final c = math.cos((sun.az - towardEquator) * _d2r).abs();
  final shadow = st.riseM * c / math.tan(sun.alt * _d2r);
  return depth + math.max(0.3, math.min(shadow, 6.0));
}

// ================================================================= layout

/// One table cell: [modules] panels stacked up the slope (1 portrait, 2 landscape).
class PlacedPanel {
  final double x0, x1; // west and east edge
  final double yLow, yHigh; // plan position of the low and the high edge
  final double zLow, zHigh; // height above the roof of the low and the high edge
  final int modules;
  const PlacedPanel({required this.x0, required this.x1, required this.yLow, required this.yHigh, required this.zLow, required this.zHigh, required this.modules});

  List<Pt> get plan => [Pt(x0, yLow), Pt(x1, yLow), Pt(x1, yHigh), Pt(x0, yHigh)];

  /// A point on the panel surface. u runs west to east, v runs from the low edge to the high edge.
  (double, double, double) at(double u, double v) => (x0 + (x1 - x0) * u, yLow + (yHigh - yLow) * v, zLow + (zHigh - zLow) * v);
}

class SouthLayout {
  final double areaM2;
  final List<PlacedPanel> cells;
  final Structure structure;
  final bool landscape;
  final double rowPitchM;
  const SouthLayout(this.areaM2, this.cells, this.structure, this.landscape, this.rowPitchM);
  int get panelCount => cells.fold(0, (a, c) => a + c.modules);
}

bool _cellFits(List<Pt> roof, double x, double y, double w, double d, double setback) {
  final xs = [x, x + w / 2, x + w];
  final ys = [y, y + d / 2, y + d];
  for (final px in xs) {
    for (final py in ys) {
      final q = Pt(px, py);
      if (!pointInPolygon(q, roof) || distToPolygonEdge(q, roof) < setback - 1e-9) return false;
    }
  }
  return true;
}

/// 6-parameter engineering clearance & walkway configuration for rooftop layouts.
class EngineeringLayoutConfig {
  final double panelGapMm;
  final double setbackMm;
  final double? interRowGapMm; // null = auto shadow-free pitch from latitude
  final double fabricationClearanceMm;
  final double walkwayWidthMm;
  final int walkwayEveryNRows; // 0 = no service walkways
  final double obstacleClearanceMm;

  const EngineeringLayoutConfig({
    this.panelGapMm = 25,
    this.setbackMm = 500,
    this.interRowGapMm,
    this.fabricationClearanceMm = 150,
    this.walkwayWidthMm = 600,
    this.walkwayEveryNRows = 0,
    this.obstacleClearanceMm = 400,
  });

  EngineeringLayoutConfig copyWith({
    double? panelGapMm,
    double? setbackMm,
    double? interRowGapMm,
    bool clearInterRowGap = false,
    double? fabricationClearanceMm,
    double? walkwayWidthMm,
    int? walkwayEveryNRows,
    double? obstacleClearanceMm,
  }) =>
      EngineeringLayoutConfig(
        panelGapMm: panelGapMm ?? this.panelGapMm,
        setbackMm: setbackMm ?? this.setbackMm,
        interRowGapMm: clearInterRowGap ? null : (interRowGapMm ?? this.interRowGapMm),
        fabricationClearanceMm: fabricationClearanceMm ?? this.fabricationClearanceMm,
        walkwayWidthMm: walkwayWidthMm ?? this.walkwayWidthMm,
        walkwayEveryNRows: walkwayEveryNRows ?? this.walkwayEveryNRows,
        obstacleClearanceMm: obstacleClearanceMm ?? this.obstacleClearanceMm,
      );
}

bool _cellClearsObstacles(double x, double y, double w, double d, List<List<Pt>> obsPolys, double clearanceM) {
  if (obsPolys.isEmpty) return true;
  final pts = [
    Pt(x, y),
    Pt(x + w, y),
    Pt(x + w, y + d),
    Pt(x, y + d),
    Pt(x + w / 2, y + d / 2),
  ];
  for (final poly in obsPolys) {
    if (poly.length < 3) continue;
    for (final q in pts) {
      if (pointInPolygon(q, poly) || distToPolygonEdge(q, poly) < clearanceM - 1e-9) {
        return false;
      }
    }
  }
  return true;
}

SouthLayout _layoutFor(
  List<Pt> roof,
  bool landscape,
  double area,
  double longMm,
  double shortMm,
  double latDeg,
  double frontFt,
  double? backFt,
  double gapMm,
  double setbackMm, {
  double? interRowGapMm,
  double fabricationClearanceMm = 0,
  double walkwayWidthMm = 0,
  int walkwayEveryNRows = 0,
  double obstacleClearanceMm = 0,
  List<List<Pt>> roofObstaclePolys = const [],
}) {
  final long = longMm / 1000, short = shortMm / 1000, gap = gapMm / 1000;
  final modules = landscape ? 2 : 1;
  final cellW = landscape ? long : short;
  final slope = landscape ? 2 * short + gap : long;
  final back = backFt ?? backLegForLatitude(latDeg, frontFt, slope);
  final st = Structure(frontFt: frontFt, backFt: back, slopeM: slope);
  final depth = st.planDepthM;
  final autoPitch = rowPitchM(st, latDeg);
  final pitch = interRowGapMm != null ? math.max(depth + 0.1, depth + interRowGapMm / 1000) : autoPitch;
  final setback = (setbackMm + fabricationClearanceMm) / 1000;
  final walkwayM = walkwayWidthMm / 1000;
  final obsClearM = obstacleClearanceMm / 1000;

  var minX = double.infinity, minY = double.infinity, maxX = -double.infinity, maxY = -double.infinity;
  for (final p in roof) {
    minX = math.min(minX, p.x);
    minY = math.min(minY, p.y);
    maxX = math.max(maxX, p.x);
    maxY = math.max(maxY, p.y);
  }
  final sx = cellW + gap;
  var best = <PlacedPanel>[];
  for (var oy = 0; oy < 6; oy++) {
    for (var ox = 0; ox < 4; ox++) {
      final cells = <PlacedPanel>[];
      var y = minY + setback + pitch * oy / 6;
      var rowIdx = 0;
      while (y + depth <= maxY - setback + 1e-9) {
        for (var x = minX + setback + sx * ox / 4; x + cellW <= maxX - setback + 1e-9; x += sx) {
          if (_cellFits(roof, x, y, cellW, depth, setback) &&
              _cellClearsObstacles(x, y, cellW, depth, roofObstaclePolys, obsClearM)) {
            cells.add(PlacedPanel(x0: x, x1: x + cellW, yLow: y, yHigh: y + depth, zLow: frontFt * ftToM, zHigh: back * ftToM, modules: modules));
          }
        }
        rowIdx++;
        y += pitch;
        if (walkwayEveryNRows > 0 && walkwayM > 0 && rowIdx % walkwayEveryNRows == 0) {
          y += walkwayM;
        }
      }
      if (cells.length > best.length) best = cells;
    }
  }
  return SouthLayout(area, best, st, landscape, pitch);
}

/// Panels on tilted tables in east-west rows, low edge towards the equator (south in India).
/// [orientation]: 0 auto (best of both), 1 portrait (1 high), 2 landscape (2 high).
/// With [backFt] null the back leg is worked out from the latitude (a 6 ft front gives about 8 ft behind at Hyderabad).
SouthLayout layoutSouthFacing(
  List<Pt> roof, {
  required double longMm,
  required double shortMm,
  required double latDeg,
  double frontFt = 6,
  double? backFt,
  int orientation = 0,
  double gapMm = 25,
  double setbackMm = 500,
  double? interRowGapMm,
  double fabricationClearanceMm = 0,
  double walkwayWidthMm = 0,
  int walkwayEveryNRows = 0,
  double obstacleClearanceMm = 0,
  List<List<Pt>> roofObstaclePolys = const [],
}) {
  final area = polygonArea(roof);
  final north = latDeg >= 0;
  final plane = north ? roof : [for (final p in roof) Pt(p.x, -p.y)];
  final obsPlane = north
      ? roofObstaclePolys
      : [
          for (final poly in roofObstaclePolys) [for (final p in poly) Pt(p.x, -p.y)],
        ];
  if (roof.length < 3 || area < 1) {
    final st = Structure(frontFt: frontFt, backFt: backFt ?? frontFt + 2, slopeM: longMm / 1000);
    return SouthLayout(area, const [], st, false, rowPitchM(st, latDeg));
  }
  final options = orientation == 1 ? [false] : (orientation == 2 ? [true] : [false, true]);
  SouthLayout? best;
  for (final land in options) {
    final c = _layoutFor(
      plane,
      land,
      area,
      longMm,
      shortMm,
      latDeg,
      frontFt,
      backFt,
      gapMm,
      setbackMm,
      interRowGapMm: interRowGapMm,
      fabricationClearanceMm: fabricationClearanceMm,
      walkwayWidthMm: walkwayWidthMm,
      walkwayEveryNRows: walkwayEveryNRows,
      obstacleClearanceMm: obstacleClearanceMm,
      roofObstaclePolys: obsPlane,
    );
    if (best == null || c.panelCount > best.panelCount) best = c;
  }
  final out = best!;
  if (north) return out;
  // southern hemisphere: mirror back, the low edge is now the north one
  final cells = [
    for (final c in out.cells) PlacedPanel(x0: c.x0, x1: c.x1, yLow: -c.yLow, yHigh: -c.yHigh, zLow: c.zLow, zHigh: c.zHigh, modules: c.modules),
  ];
  return SouthLayout(out.areaM2, cells, out.structure, out.landscape, out.rowPitchM);
}

// ============================================================== obstacles

/// A prism that can cast shade: building, tree, water tank, wall.
class Obstacle {
  final List<Pt> footprint;
  final double baseM, topM; // heights above the ground
  final String label;
  const Obstacle(this.footprint, this.baseM, this.topM, this.label);
}

List<Pt> circlePolygon(Pt c, double r, {int n = 8}) => [
      for (var i = 0; i < n; i++) Pt(c.x + r * math.cos(2 * math.pi * i / n), c.y + r * math.sin(2 * math.pi * i / n)),
    ];

/// Rays from [x],[y] at height [zAbs] towards the sun: where they are inside [poly].
List<(double, double)> _rayIntervals(double px, double py, double ux, double uy, List<Pt> poly, double maxT) {
  final ts = <double>[];
  for (var i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    final ex = b.x - a.x, ey = b.y - a.y;
    final den = ux * ey - uy * ex;
    if (den.abs() < 1e-12) continue;
    final wx = a.x - px, wy = a.y - py;
    final t = (wx * ey - wy * ex) / den;
    final s = (wx * uy - wy * ux) / den;
    if (s >= 0 && s < 1 && t > 1e-9) ts.add(t);
  }
  ts.sort();
  final out = <(double, double)>[];
  var i = 0;
  if (pointInPolygon(Pt(px, py), poly)) {
    if (ts.isEmpty) {
      out.add((0.0, maxT));
    } else {
      out.add((0.0, ts[0]));
      i = 1;
    }
  }
  for (; i + 1 < ts.length; i += 2) {
    out.add((ts[i], ts[i + 1]));
  }
  return out;
}

/// True when something in [obs] stands between the point and the sun.
bool pointShaded(double x, double y, double zAbs, SunVec sun, List<Obstacle> obs) {
  if (!sun.up) return true;
  final tanAlt = math.tan(sun.alt * _d2r);
  for (final o in obs) {
    if (o.topM <= zAbs) continue; // the ray only rises, so a lower prism cannot block it
    final maxT = (o.topM - zAbs) / tanAlt;
    for (final iv in _rayIntervals(x, y, sun.ux, sun.uy, o.footprint, maxT + 1)) {
      if (iv.$1 <= maxT && zAbs + iv.$2 * tanAlt >= o.baseM) return true;
    }
  }
  return false;
}

/// Share (0..1) of a table cell that is in shade: 3 x 3 points on its surface.
double cellShadeFraction(PlacedPanel c, double roofHeightM, SunVec sun, List<Obstacle> obs) {
  if (!sun.up) return 1;
  var n = 0, k = 0;
  for (var i = 0; i < 3; i++) {
    for (var j = 0; j < 3; j++) {
      final p = c.at((i + .5) / 3, (j + .5) / 3);
      n++;
      if (pointShaded(p.$1, p.$2, roofHeightM + p.$3, sun, obs)) k++;
    }
  }
  return k / n;
}

class ShadeReport {
  final int total, clearAllDay, shadedSomeHour;
  const ShadeReport(this.total, this.clearAllDay, this.shadedSomeHour);
}

/// Hourly check between [fromHour] and [toHour] (solar time) on one design day.
ShadeReport designHoursReport(List<PlacedPanel> cells, double roofHeightM, double latDeg, DesignDay day, List<Obstacle> obs, {int fromHour = 9, int toHour = 15}) {
  var total = 0, clear = 0;
  for (final c in cells) {
    total += c.modules;
    var shaded = false;
    for (var h = fromHour; h <= toHour && !shaded; h++) {
      if (cellShadeFraction(c, roofHeightM, sunAtSolarHour(latDeg, day.dayOfYear, h.toDouble()), obs) > 0) shaded = true;
    }
    if (!shaded) clear += c.modules;
  }
  return ShadeReport(total, clear, total - clear);
}

// ================================================================= shadows

List<Pt> convexHull(List<Pt> pts) {
  final p = [...pts]..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  if (p.length < 3) return p;
  double cross(Pt o, Pt a, Pt b) => (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  final lower = <Pt>[];
  for (final q in p) {
    while (lower.length >= 2 && cross(lower[lower.length - 2], lower.last, q) <= 0) {
      lower.removeLast();
    }
    lower.add(q);
  }
  final upper = <Pt>[];
  for (final q in p.reversed) {
    while (upper.length >= 2 && cross(upper[upper.length - 2], upper.last, q) <= 0) {
      upper.removeLast();
    }
    upper.add(q);
  }
  lower.removeLast();
  upper.removeLast();
  return [...lower, ...upper];
}

/// Horizontal shift of a shadow per metre of height: shadows fall away from the sun.
(double, double) _shadowShift(SunVec sun) {
  final k = 1 / math.tan(math.max(sun.alt, 3.0) * _d2r);
  return (-sun.ux * k, -sun.uy * k);
}

/// Shadows of the panel tables on the roof surface.
List<List<Pt>> panelShadows(List<PlacedPanel> cells, SunVec sun) {
  if (!sun.up) return const [];
  final s = _shadowShift(sun);
  Pt f(double x, double y, double z) => Pt(x + z * s.$1, y + z * s.$2);
  return [
    for (final c in cells) [f(c.x0, c.yLow, c.zLow), f(c.x1, c.yLow, c.zLow), f(c.x1, c.yHigh, c.zHigh), f(c.x0, c.yHigh, c.zHigh)],
  ];
}

/// Shadows of buildings, trees and tanks that reach the roof level.
List<List<Pt>> obstacleShadows(List<Obstacle> obs, double roofHeightM, SunVec sun) {
  if (!sun.up) return const [];
  final s = _shadowShift(sun);
  final out = <List<Pt>>[];
  for (final o in obs) {
    final hTop = o.topM - roofHeightM;
    if (hTop <= 0) continue;
    final hBase = math.max(0.0, o.baseM - roofHeightM);
    final pts = <Pt>[
      for (final p in o.footprint) Pt(p.x + hBase * s.$1, p.y + hBase * s.$2),
      for (final p in o.footprint) Pt(p.x + hTop * s.$1, p.y + hTop * s.$2),
    ];
    final hull = convexHull(pts);
    if (hull.length >= 3) out.add(hull);
  }
  return out;
}

// ================================================================ OpenStreetMap

class OsmBuilding {
  final int id;
  final List<(double, double)> ring; // lat, lon, not closed
  final double? heightM;
  final String name;
  const OsmBuilding(this.id, this.ring, this.heightM, this.name);
}

class OsmTree {
  final double lat, lon;
  final double? heightM;
  const OsmTree(this.lat, this.lon, this.heightM);
}

class OsmScene {
  final List<OsmBuilding> buildings;
  final List<OsmTree> trees;
  const OsmScene(this.buildings, this.trees);
}

String overpassQuery(double lat, double lon, {int radiusM = 70}) =>
    '[out:json][timeout:20];(way["building"](around:$radiusM,$lat,$lon);node["natural"="tree"](around:$radiusM,$lat,$lon););out geom;';

double? _num(Object? v) => v == null ? null : double.tryParse(v.toString().trim());

/// Height in metres from the OSM tags: "height" (m or ft) or "building:levels" x 3.2 m.
double? osmHeightM(Map<String, dynamic> tags) {
  final h = tags['height'] ?? tags['building:height'];
  if (h != null) {
    final m = RegExp(r"^\s*([0-9]+(?:[.,][0-9]+)?)\s*(m|ft|feet|')?\s*$").firstMatch(h.toString());
    if (m != null) {
      final v = double.tryParse(m.group(1)!.replaceAll(',', '.'));
      if (v != null && v > 0) {
        final unit = m.group(2) ?? 'm';
        return unit == 'm' ? v : v * ftToM;
      }
    }
  }
  final lv = _num(tags['building:levels']);
  if (lv != null && lv > 0) return lv * 3.2;
  return null;
}

OsmScene parseOverpass(String body) {
  final j = jsonDecode(body);
  final els = j is Map ? (j['elements'] as List? ?? const []) : const [];
  final buildings = <OsmBuilding>[];
  final trees = <OsmTree>[];
  for (final e in els) {
    if (e is! Map) continue;
    final tags = ((e['tags'] as Map?) ?? const {}).cast<String, dynamic>();
    if (e['type'] == 'way' && tags.containsKey('building')) {
      final g = (e['geometry'] as List?) ?? const [];
      final ring = <(double, double)>[];
      for (final p in g) {
        if (p is Map && p['lat'] is num && p['lon'] is num) ring.add(((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()));
      }
      if (ring.length > 1 && ring.first == ring.last) ring.removeLast();
      if (ring.length >= 3) buildings.add(OsmBuilding((e['id'] as num?)?.toInt() ?? 0, ring, osmHeightM(tags), (tags['name'] as String?) ?? ''));
    } else if (e['type'] == 'node' && tags['natural'] == 'tree' && e['lat'] is num && e['lon'] is num) {
      trees.add(OsmTree((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble(), _num(tags['height'])));
    }
  }
  return OsmScene(buildings, trees);
}

/// The building that contains the point, otherwise the nearest outline within [maxEdgeM].
OsmBuilding? pickBuilding(OsmScene scene, double lat, double lon, {double maxEdgeM = 25}) {
  final proj = RoofProjection(lat, lon);
  const origin = Pt(0, 0);
  OsmBuilding? inside;
  var insideArea = double.infinity;
  OsmBuilding? near;
  var nearD = double.infinity;
  for (final b in scene.buildings) {
    final poly = [for (final r in b.ring) proj.toLocal(r.$1, r.$2)];
    if (pointInPolygon(origin, poly)) {
      final a = polygonArea(poly);
      if (a < insideArea) {
        insideArea = a;
        inside = b;
      }
    } else {
      final d = distToPolygonEdge(origin, poly);
      if (d < nearD) {
        nearD = d;
        near = b;
      }
    }
  }
  if (inside != null) return inside;
  return nearD <= maxEdgeM ? near : null;
}

// ==================================================================== export

/// ASCII DXF (R12): roof outline, panel tables and obstacles, in metres.
String southDxf(List<Pt> roof, SouthLayout layout, List<Obstacle> obs) {
  final b = StringBuffer('0\nSECTION\n2\nENTITIES\n');
  void line(String layer, Pt a, Pt c) {
    b.write('0\nLINE\n8\n$layer\n10\n${a.x.toStringAsFixed(4)}\n20\n${a.y.toStringAsFixed(4)}\n30\n0.0\n11\n${c.x.toStringAsFixed(4)}\n21\n${c.y.toStringAsFixed(4)}\n31\n0.0\n');
  }

  void ring(String layer, List<Pt> p) {
    for (var i = 0; i < p.length; i++) {
      line(layer, p[i], p[(i + 1) % p.length]);
    }
  }

  ring('ROOF_BOUNDARY', roof);
  for (final c in layout.cells) {
    ring('PANELS', c.plan);
  }
  for (final o in obs) {
    ring('OBSTACLES', o.footprint);
  }
  b.write('0\nENDSEC\n0\nEOF\n');
  return b.toString();
}
