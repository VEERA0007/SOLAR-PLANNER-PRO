import 'dart:math' as math;
import 'accounts.dart';

/// Distance in metres between two GPS points (haversine).
double haversineM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

enum CheckKind { office, field }

class CheckClass {
  final CheckKind kind;
  final double distanceM; // -1 when the office position is not set
  const CheckClass(this.kind, this.distanceM);
}

/// Office Check In when the phone is within [radiusM] of the office, otherwise a field check-in
/// that needs a live photo. When no office position is set nobody counts as "in office".
CheckClass classifyCheckIn({
  required double lat,
  required double lng,
  double? officeLat,
  double? officeLng,
  double radiusM = kOfficeRadiusM,
}) {
  if (officeLat == null || officeLng == null) return const CheckClass(CheckKind.field, -1);
  final d = haversineM(lat, lng, officeLat, officeLng);
  return CheckClass(d <= radiusM ? CheckKind.office : CheckKind.field, d);
}
