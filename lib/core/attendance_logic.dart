import 'dart:math' as math;
import 'accounts.dart';
import 'emp_data.dart';

const int kOfficeStartHour = 9; // 9:00 AM
const int kOfficeHalfDayCutoffHour = 13; // 1:00 PM
const int kOfficeEndHour = 18; // 6:00 PM
const double kEarnedLeaveOvertimeHours = 24.0; // 24 overtime hrs = 1 Earned Leave
const double kDefaultTourRatePerKm = 3.0; // Rs. 3 per km

/// Default background office coordinates (Admin-configurable; hidden from employee check-in card).
const double kDefaultOfficeLat = 17.4401;
const double kDefaultOfficeLng = 78.3489;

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

bool canPunchInAt(DateTime dt) => dt.hour < kOfficeEndHour;
bool isHalfDayPunchIn(DateTime dt) => dt.hour >= kOfficeHalfDayCutoffHour && dt.hour < kOfficeEndHour;

double computeSessionOvertimeHours(Attendance a) {
  if (a.outMs == null || a.outMs! <= a.inMs) return 0;
  final start = DateTime.fromMillisecondsSinceEpoch(a.inMs);
  final end = DateTime.fromMillisecondsSinceEpoch(a.outMs!);
  final officeStart = DateTime(start.year, start.month, start.day, kOfficeStartHour, 0);
  final officeEnd = DateTime(start.year, start.month, start.day, kOfficeEndHour, 0);
  double extraMs = 0;
  if (start.isBefore(officeStart)) {
    final beforeEnd = end.isBefore(officeStart) ? end : officeStart;
    extraMs += math.max(0, beforeEnd.difference(start).inMilliseconds);
  }
  if (end.isAfter(officeEnd)) {
    final afterStart = start.isAfter(officeEnd) ? start : officeEnd;
    extraMs += math.max(0, end.difference(afterStart).inMilliseconds);
  }
  return extraMs / 3600000.0;
}

enum CalendarDayStatus {
  none,
  weeklyOff,
  present,
  absent,
  casual,
  sick,
  earned,
  halfDay,
  lossOfPay,
  missedPunch,
}

String calendarStatusLabel(CalendarDayStatus s) => switch (s) {
      CalendarDayStatus.present => 'Present',
      CalendarDayStatus.absent => 'Absent',
      CalendarDayStatus.casual => 'Casual',
      CalendarDayStatus.sick => 'Sick',
      CalendarDayStatus.earned => 'Earned',
      CalendarDayStatus.halfDay => 'Half day',
      CalendarDayStatus.lossOfPay => 'Loss of pay',
      CalendarDayStatus.missedPunch => 'Missed punch',
      CalendarDayStatus.weeklyOff => 'Weekly off',
      CalendarDayStatus.none => 'No record',
    };

CalendarDayStatus statusFromKey(String key) => switch (key.toLowerCase().trim()) {
      'present' => CalendarDayStatus.present,
      'absent' => CalendarDayStatus.absent,
      'casual' || 'casual leave' => CalendarDayStatus.casual,
      'sick' || 'sick leave' => CalendarDayStatus.sick,
      'earned' || 'earned leave' => CalendarDayStatus.earned,
      'half_day' || 'half day' || 'halfday' => CalendarDayStatus.halfDay,
      'loss_of_pay' || 'loss of pay' || 'lop' => CalendarDayStatus.lossOfPay,
      _ => CalendarDayStatus.none,
    };

CalendarDayStatus resolveDayStatus({
  required DateTime date,
  required EmpData emp,
  DateTime? referenceNow,
}) {
  final now = referenceNow ?? DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final d = DateTime(date.year, date.month, date.day);
  final key = dayKey(d);

  final ov = emp.overrideFor(key);
  if (ov != null) {
    final mapped = statusFromKey(ov.status);
    if (mapped != CalendarDayStatus.none) return mapped;
  }

  for (final l in emp.leaves) {
    if (l.status != 'Approved') continue;
    final fromD = DateTime.tryParse(l.from);
    final toD = DateTime.tryParse(l.to);
    if (fromD != null && toD != null) {
      final f = DateTime(fromD.year, fromD.month, fromD.day);
      final t = DateTime(toD.year, toD.month, toD.day);
      if (!d.isBefore(f) && !d.isAfter(t)) {
        final lt = l.type.toLowerCase();
        if (lt.contains('casual')) return CalendarDayStatus.casual;
        if (lt.contains('sick')) return CalendarDayStatus.sick;
        if (lt.contains('earned')) return CalendarDayStatus.earned;
        if (lt.contains('half')) return CalendarDayStatus.halfDay;
        if (lt.contains('loss')) return CalendarDayStatus.lossOfPay;
      }
    }
  }

  final sessions = emp.sessionsOn(key);
  if (sessions.isNotEmpty) {
    final earliestIn = sessions.map((e) => e.inMs).reduce(math.min);
    final firstInDt = DateTime.fromMillisecondsSinceEpoch(earliestIn);
    final hasUnclosedPast = d.isBefore(today) && sessions.any((e) => e.outMs == null);
    if (hasUnclosedPast) return CalendarDayStatus.missedPunch;
    if (isHalfDayPunchIn(firstInDt)) return CalendarDayStatus.halfDay;
    return CalendarDayStatus.present;
  }

  if (d.weekday == DateTime.sunday) return CalendarDayStatus.weeklyOff;
  if (!d.isBefore(today)) return CalendarDayStatus.none;

  final hasEarlierRecord = emp.attendance.any((a) {
    final ad = DateTime.tryParse(a.day);
    return ad != null && !ad.isAfter(d);
  });
  return hasEarlierRecord ? CalendarDayStatus.absent : CalendarDayStatus.none;
}

class LeaveBalanceSummary {
  final int casualAccrued, casualUsed, casualAvailable;
  final int sickAccrued, sickUsed, sickAvailable;
  final double overtimeHours;
  final int earnedAccrued, earnedUsed, earnedAvailable;

  const LeaveBalanceSummary({
    required this.casualAccrued,
    required this.casualUsed,
    required this.casualAvailable,
    required this.sickAccrued,
    required this.sickUsed,
    required this.sickAvailable,
    required this.overtimeHours,
    required this.earnedAccrued,
    required this.earnedUsed,
    required this.earnedAvailable,
  });
}

LeaveBalanceSummary computeLeaveBalances(EmpData emp, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final y = ref.year;
  final m = ref.month;

  final casualAccrued = m;
  int casualUsed = 0, sickUsed = 0, earnedUsed = 0;

  for (final l in emp.leaves) {
    if (l.status == 'Cancelled' || l.status == 'Rejected') continue;
    final fromD = DateTime.tryParse(l.from);
    if (fromD == null) continue;
    final lt = l.type.toLowerCase();
    if (lt.contains('casual') && fromD.year == y) {
      casualUsed += l.days;
    } else if (lt.contains('sick') && fromD.year == y && fromD.month == m) {
      sickUsed += l.days;
    } else if (lt.contains('earned') && fromD.year == y) {
      earnedUsed += l.days;
    }
  }

  for (final ov in emp.overrides.values) {
    final d = DateTime.tryParse(ov.day);
    if (d == null) continue;
    final st = statusFromKey(ov.status);
    if (st == CalendarDayStatus.casual && d.year == y) casualUsed += 1;
    if (st == CalendarDayStatus.sick && d.year == y && d.month == m) sickUsed += 1;
    if (st == CalendarDayStatus.earned && d.year == y) earnedUsed += 1;
  }

  double overtimeHrs = 0;
  for (final a in emp.attendance) {
    final d = DateTime.tryParse(a.day);
    if (d != null && d.year == y) overtimeHrs += computeSessionOvertimeHours(a);
  }
  final earnedAccrued = (overtimeHrs / kEarnedLeaveOvertimeHours).floor();

  return LeaveBalanceSummary(
    casualAccrued: casualAccrued,
    casualUsed: casualUsed,
    casualAvailable: math.max(0, casualAccrued - casualUsed),
    sickAccrued: 1,
    sickUsed: sickUsed,
    sickAvailable: math.max(0, 1 - sickUsed),
    overtimeHours: overtimeHrs,
    earnedAccrued: earnedAccrued,
    earnedUsed: earnedUsed,
    earnedAvailable: math.max(0, earnedAccrued - earnedUsed),
  );
}
