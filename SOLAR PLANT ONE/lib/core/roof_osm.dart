import 'package:http/http.dart' as http;
import 'roof_solar.dart';

const _endpoints = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
];

/// Buildings and trees around a point from OpenStreetMap (Overpass API). Returns null when
/// no server could be reached; an empty scene means OpenStreetMap has nothing mapped there.
Future<OsmScene?> fetchOsmScene(double lat, double lon, {int radiusM = 70}) async {
  final q = overpassQuery(lat, lon, radiusM: radiusM);
  for (final url in _endpoints) {
    try {
      final r = await http.post(Uri.parse(url), body: {'data': q}).timeout(const Duration(seconds: 25));
      if (r.statusCode == 200) return parseOverpass(r.body);
    } catch (_) {
      // try the next server
    }
  }
  return null;
}
