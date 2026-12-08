import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:solar_plant/core/roof.dart';
import 'package:solar_plant/core/roof_solar.dart';

const hyderabad = 17.385;

// 14 m east-west x 9 m north-south roof
const roof = [Pt(0, 0), Pt(14, 0), Pt(14, 9), Pt(0, 9)];

void main() {
  group('sun', () {
    test('solar noon is due south with the expected height', () {
      final s = sunAtSolarHour(hyderabad, 355, 12); // 21 Dec
      expect(s.az, closeTo(180, 0.5));
      expect(s.alt, closeTo(90 - hyderabad - 23.44, 0.5));
    });
    test('morning sun is in the east, afternoon sun in the west', () {
      expect(sunAtSolarHour(hyderabad, 80, 9).az, lessThan(180));
      expect(sunAtSolarHour(hyderabad, 80, 15).az, greaterThan(180));
    });
    test('night has no sun', () {
      expect(sunAtSolarHour(hyderabad, 355, 0).up, false);
    });
  });

  group('structure', () {
    test('6 ft front and 8 ft back under a 2.278 m panel gives about 15 degrees', () {
      const st = Structure(frontFt: 6, backFt: 8, slopeM: 2.278);
      expect(st.tiltDeg, closeTo(15.5, 0.3));
      expect(st.planDepthM, closeTo(2.278 * math.cos(st.tiltRad), 1e-9));
    });
    test('the back leg worked out for Hyderabad is close to 8 ft', () {
      expect(backLegForLatitude(hyderabad, 6, 2.278), closeTo(8.2, 0.2));
    });
    test('row pitch is larger than the table depth', () {
      const st = Structure(frontFt: 6, backFt: 8, slopeM: 2.278);
      expect(rowPitchM(st, hyderabad), greaterThan(st.planDepthM + 0.3));
    });
  });

  group('south facing layout', () {
    final l = layoutSouthFacing(roof, longMm: 2278, shortMm: 1134, latDeg: hyderabad, frontFt: 6, backFt: 8, setbackMm: 500);

    test('places panels', () {
      expect(l.panelCount, greaterThan(10));
    });
    test('low edge is on the south side, high edge behind it', () {
      for (final c in l.cells) {
        expect(c.yLow, lessThan(c.yHigh));
        expect(c.zLow, closeTo(6 * ftToM, 1e-9));
        expect(c.zHigh, closeTo(8 * ftToM, 1e-9));
      }
    });
    test('everything stays inside the roof with the setback', () {
      for (final c in l.cells) {
        for (final q in c.plan) {
          expect(pointInPolygon(q, roof), true);
          expect(distToPolygonEdge(q, roof), greaterThanOrEqualTo(.5 - 1e-6));
        }
      }
    });
    test('rows are at least one pitch apart and cells in a row do not overlap', () {
      final ys = l.cells.map((c) => c.yLow).toSet().toList()..sort();
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i] - ys[i - 1], greaterThanOrEqualTo(l.rowPitchM - 1e-6));
      }
      for (final a in l.cells) {
        for (final b in l.cells) {
          if (identical(a, b) || (a.yLow - b.yLow).abs() > 1e-9) continue;
          final overlap = math.min(a.x1, b.x1) - math.max(a.x0, b.x0);
          expect(overlap, lessThanOrEqualTo(1e-9));
        }
      }
    });
    test('a roof that is too small for the setback gets no panels', () {
      expect(layoutSouthFacing(roof, longMm: 2278, shortMm: 1134, latDeg: hyderabad, setbackMm: 6000).panelCount, 0);
    });
    test('south hemisphere mirrors the layout', () {
      final s = layoutSouthFacing(roof, longMm: 2278, shortMm: 1134, latDeg: -33.9, frontFt: 6, backFt: 8);
      expect(s.panelCount, greaterThan(0));
      for (final c in s.cells) {
        expect(c.yLow, greaterThan(c.yHigh)); // low edge on the north side
      }
    });
  });

  group('shadow', () {
    final l = layoutSouthFacing(roof, longMm: 2278, shortMm: 1134, latDeg: hyderabad, frontFt: 6, backFt: 8, setbackMm: 500);
    const roofH = 7.0;
    final noon = sunAtSolarHour(hyderabad, 355, 12);

    test('open roof: nothing is shaded at noon, so every panel is green', () {
      for (final c in l.cells) {
        expect(cellShadeFraction(c, roofH, noon, const []), 0);
      }
    });
    test('open roof: no obstacles means no panel is shaded from 9:00 to 15:00 on 21 Dec', () {
      final r = designHoursReport(l.cells, roofH, hyderabad, kDesignDays[0], const []);
      expect(r.clearAllDay, r.total);
    });
    test('the front row does not shade the next row at 9:00 on 21 Dec', () {
      final sun = sunAtSolarHour(hyderabad, 355, 9);
      final rows = l.cells.map((c) => c.yLow).toSet().toList()..sort();
      expect(rows.length, greaterThan(1));
      final front = l.cells.firstWhere((c) => c.yLow == rows[0]);
      final next = l.cells.firstWhere((c) => c.yLow == rows[1]);
      // the ray over the front row's high edge comes down to the height of the next row's low edge
      // at this distance north of the high edge
      final k = 1 / math.tan(sun.alt * math.pi / 180);
      final reach = front.yHigh + (front.zHigh - next.zLow) * (-math.cos(sun.az * math.pi / 180)) * k;
      expect(next.yLow, greaterThanOrEqualTo(reach - 1e-6));
    });
    test('a tall wall to the south shades the panels in winter', () {
      // a 16 m building right next to the south edge of a 7 m high roof
      const wall = Obstacle([Pt(-10, -3), Pt(30, -3), Pt(30, -1), Pt(-10, -1)], 0, 16, 'tower');
      final r = designHoursReport(l.cells, roofH, hyderabad, kDesignDays[0], const [wall]);
      expect(r.shadedSomeHour, greaterThan(0));
    });
    test('a wall to the north does not shade a south facing roof at noon', () {
      const wall = Obstacle([Pt(-10, 12), Pt(30, 12), Pt(30, 14), Pt(-10, 14)], 0, 16, 'north wall');
      for (final c in l.cells) {
        expect(cellShadeFraction(c, roofH, noon, const [wall]), 0);
      }
    });
    test('a water tank on the roof throws a shadow that reaches panels', () {
      // 1.5 m tank right in front of the first row, on the roof (base = roof height)
      final row0 = l.cells.where((c) => c.yLow == l.cells.map((e) => e.yLow).reduce(math.min)).first;
      final tank = Obstacle(
        circlePolygon(Pt((row0.x0 + row0.x1) / 2, row0.yLow - 0.4), 0.3),
        roofH,
        roofH + 4,
        'tank',
      );
      // at solar noon the sun is due south, so the tank right in front of the cell shades it
      expect(cellShadeFraction(row0, roofH, noon, [tank]), greaterThan(0));
    });
    test('obstacle shadows are projected away from the sun', () {
      final sun = sunAtSolarHour(hyderabad, 355, 9); // sun in the south-east, shadows fall north-west
      const o = Obstacle([Pt(0, 0), Pt(1, 0), Pt(1, 1), Pt(0, 1)], 0, 10, 'pole');
      final sh = obstacleShadows([o], 0, sun);
      expect(sh.length, 1);
      final cx = sh.first.fold<double>(0, (a, p) => a + p.x) / sh.first.length;
      final cy = sh.first.fold<double>(0, (a, p) => a + p.y) / sh.first.length;
      expect(cx, lessThan(0.5));
      expect(cy, greaterThan(0.5));
    });
    test('convex hull of a square with an inner point is the square', () {
      final h = convexHull(const [Pt(0, 0), Pt(2, 0), Pt(2, 2), Pt(0, 2), Pt(1, 1)]);
      expect(h.length, 4);
      expect(polygonArea(h), closeTo(4, 1e-9));
    });
  });

  group('OpenStreetMap', () {
    const sample = '''
{"elements":[
 {"type":"way","id":11,"tags":{"building":"yes","building:levels":"2","name":"Home"},
  "geometry":[{"lat":17.38500,"lon":78.48600},{"lat":17.38500,"lon":78.48620},{"lat":17.38516,"lon":78.48620},{"lat":17.38516,"lon":78.48600},{"lat":17.38500,"lon":78.48600}]},
 {"type":"way","id":12,"tags":{"building":"house","height":"12 m"},
  "geometry":[{"lat":17.38530,"lon":78.48600},{"lat":17.38530,"lon":78.48620},{"lat":17.38545,"lon":78.48620},{"lat":17.38545,"lon":78.48600}]},
 {"type":"way","id":13,"tags":{"highway":"residential"},"geometry":[{"lat":17.3,"lon":78.4},{"lat":17.31,"lon":78.41}]},
 {"type":"node","id":21,"lat":17.38520,"lon":78.48630,"tags":{"natural":"tree","height":"8"}}
]}''';

    test('parses buildings, heights and trees', () {
      final sc = parseOverpass(sample);
      expect(sc.buildings.length, 2);
      expect(sc.buildings[0].ring.length, 4); // closing point removed
      expect(sc.buildings[0].heightM, closeTo(6.4, 1e-9));
      expect(sc.buildings[0].name, 'Home');
      expect(sc.buildings[1].heightM, 12);
      expect(sc.trees.length, 1);
      expect(sc.trees.first.heightM, 8);
    });
    test('height tags in feet are converted', () {
      expect(osmHeightM({'height': '40 ft'}), closeTo(12.192, 1e-6));
      expect(osmHeightM({'height': '9.5'}), 9.5);
      expect(osmHeightM({'foo': 'bar'}), isNull);
    });
    test('picks the building you are standing in, else the nearest one', () {
      final sc = parseOverpass(sample);
      expect(pickBuilding(sc, 17.38508, 78.48610)?.id, 11);
      // on the road between the two, about 7 m from each: nearest within 25 m
      expect(pickBuilding(sc, 17.38522, 78.48610), isNotNull);
      // far away
      expect(pickBuilding(sc, 17.40, 78.50), isNull);
    });
    test('the query asks for buildings and trees around the point', () {
      final q = overpassQuery(17.385, 78.4867);
      expect(q, contains('way["building"]'));
      expect(q, contains('"natural"="tree"'));
      expect(q, contains('out geom'));
    });
  });

  test('DXF has the three layers', () {
    final l = layoutSouthFacing(roof, longMm: 2278, shortMm: 1134, latDeg: hyderabad);
    final dxf = southDxf(roof, l, const [Obstacle([Pt(0, 0), Pt(1, 0), Pt(1, 1)], 0, 3, 'x')]);
    expect(dxf, contains('ROOF_BOUNDARY'));
    expect(dxf, contains('PANELS'));
    expect(dxf, contains('OBSTACLES'));
  });
}
