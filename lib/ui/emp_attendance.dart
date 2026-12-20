import 'dart:io' show File;
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import '../core/accounts.dart';
import '../core/attendance_logic.dart';
import '../core/calc.dart';
import '../core/emp_data.dart';
import '../core/media_cache.dart';
import '../core/org_sync.dart';
import '../core/store.dart';
import 'photo.dart';
import 'theme.dart';
import 'widgets.dart';

String _ymd(DateTime d) => dayKey(d);
String durText(Duration d) => '${d.inHours}h ${(d.inMinutes % 60).toString().padLeft(2, '0')}m';

const _monthsFull = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _weekdaysFull = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

class AttendancePage extends StatefulWidget {
  final AppState state;
  const AttendancePage({super.key, required this.state});
  @override
  State<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends State<AttendancePage> with SingleTickerProviderStateMixin {
  late final TabController tc = TabController(length: 3, vsync: this);
  @override
  void dispose() {
    tc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      appBar: AppBar(
        backgroundColor: C.bg,
        elevation: 0,
        title: const Text('Attendance', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: PillTabs(controller: tc, labels: const ['Attendance', 'Leaves', 'Tour Bills']),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: widget.state.emp,
                  builder: (context, _) => TabBarView(controller: tc, children: [
                    _AttendanceTab(state: widget.state),
                    _LeavesTab(state: widget.state),
                    _ToursTab(state: widget.state),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _AttendanceTab extends StatefulWidget {
  final AppState state;
  const _AttendanceTab({required this.state});
  @override
  State<_AttendanceTab> createState() => _AttendanceTabState();
}

class _AttendanceTabState extends State<_AttendanceTab> {
  bool busy = false;
  String msg = '';
  bool err = false;
  late DateTime viewMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  late DateTime selectedDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  AppState get s => widget.state;
  EmpData get emp => s.emp;
  double get officeLat => kOfficeLat ?? emp.officeLat ?? kDefaultOfficeLat;
  double get officeLng => kOfficeLng ?? emp.officeLng ?? kDefaultOfficeLng;

  void _say(String m, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      msg = m;
      err = error;
    });
  }

  Future<Position?> _position({bool required = true}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (required) _say('Turn on location (GPS) on your phone and try again.', error: true);
        return null;
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
        if (required) _say('Location permission is needed for attendance. Allow it in phone Settings.', error: true);
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 20));
      if (pos.isMocked) {
        _say('A fake (mock) location is switched on. Turn it off to continue.', error: true);
        return null;
      }
      if (required && pos.accuracy > 100) {
        _say('GPS signal is weak (about ${pos.accuracy.round()} m). Move to an open area and try again.', error: true);
        return null;
      }
      return pos;
    } catch (_) {
      if (required) _say('Could not read your location. Check GPS and try again.', error: true);
      return null;
    }
  }

  Future<String> _savePhoto(XFile x, String id, String category) async {
    return MediaCacheService.cacheCapturedImage(
      file: x,
      id: id,
      category: category,
      ownerMobile: s.loginMobile,
      serverBaseUrl: OrgSyncService.resolveEffectiveServerUrl(s.prefs.backendUrl),
      authRole: s.role?.name ?? '',
      ticketHash: s.syncTicketHash,
    );
  }

  Future<String> _livePhoto(String id) async {
    final picker = ImagePicker();
    while (mounted) {
      XFile? x;
      try {
        x = await picker.pickImage(
          source: ImageSource.camera,
          preferredCameraDevice: CameraDevice.front,
          maxWidth: 900,
          imageQuality: 70,
        );
      } catch (_) {
        _say('Could not open the camera. Allow Camera in phone Settings and try again.', error: true);
        return '';
      }
      if (x == null || !mounted) return '';
      final saved = await _savePhoto(x, id, 'attendance');
      if (!mounted) return '';
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm your face'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: 260,
                width: 260,
                child: photoImage(saved) == null
                    ? const Icon(Icons.person, size: 80)
                    : Image(image: photoImage(saved)!, fit: BoxFit.cover),
              ),
            ),
            const SizedBox(height: 10),
            Text('Your face should be clear and fully visible.', textAlign: TextAlign.center, style: TextStyle(color: C.mute, fontSize: 13)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('Retake')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Use this photo')),
          ],
        ),
      );
      if (ok == true) return saved;
      if (!kIsWeb) {
        try {
          File(saved).deleteSync();
        } catch (_) {}
      }
    }
    return '';
  }

  Future<void> _checkIn() async {
    final nowCheck = DateTime.now();
    if (!canPunchInAt(nowCheck)) {
      _say('Punch In is not available after 6:00 PM. Only Punch Out is allowed.', error: true);
      return;
    }
    if (emp.open != null || busy) return;
    setState(() {
      busy = true;
      msg = 'Finding your location...';
      err = false;
    });
    try {
      final pos = await _position();
      if (pos == null) return;
      final cls = classifyCheckIn(lat: pos.latitude, lng: pos.longitude, officeLat: officeLat, officeLng: officeLng);
      final id = DateTime.now().millisecondsSinceEpoch.toString();
      var photo = '';
      if (cls.kind == CheckKind.field) {
        _say('Field location detected. Please capture a live photo.');
        photo = await _livePhoto(id);
        if (photo.isEmpty) {
          _say('Check-in cancelled. A live photo is required outside office.', error: true);
          return;
        }
      }
      final now = DateTime.now();
      emp.addAttendance(Attendance(
        id: id,
        day: _ymd(now),
        inMs: now.millisecondsSinceEpoch,
        inOffice: cls.kind == CheckKind.office,
        distanceM: cls.distanceM,
        lat: pos.latitude,
        lng: pos.longitude,
        photo: photo,
      ));
      final halfNote = isHalfDayPunchIn(now) ? ' (Marked Half Day — after 1:00 PM)' : '';
      _say('Checked in at ${clockText(now.millisecondsSinceEpoch)}$halfNote.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _checkOut() async {
    if (emp.open == null || busy) return;
    setState(() {
      busy = true;
      msg = 'Checking out...';
      err = false;
    });
    try {
      final pos = await _position(required: false);
      emp.checkOut(lat: pos?.latitude, lng: pos?.longitude);
      _say('Checked out at ${clockText(DateTime.now().millisecondsSinceEpoch)}.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Color _statusColor(CalendarDayStatus st) => switch (st) {
        CalendarDayStatus.present => const Color(0xFF059669),
        CalendarDayStatus.absent => const Color(0xFFDC2626),
        CalendarDayStatus.casual => const Color(0xFF2563EB),
        CalendarDayStatus.sick => const Color(0xFF7C3AED),
        CalendarDayStatus.earned => const Color(0xFF0D9488),
        CalendarDayStatus.halfDay => const Color(0xFFEA580C),
        CalendarDayStatus.lossOfPay => const Color(0xFFDB2777),
        CalendarDayStatus.missedPunch => const Color(0xFFD97706),
        CalendarDayStatus.weeklyOff => C.mute,
        CalendarDayStatus.none => C.mute,
      };

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final todayKey = _ymd(now);
    final open = emp.open;
    final workedToday = emp.workedOn(todayKey);
    final canIn = canPunchInAt(now);

    final year = viewMonth.year;
    final month = viewMonth.month;
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    final firstWeekdaySun0 = DateTime(year, month, 1).weekday % 7;

    int cPresent = 0, cAbsent = 0, cCasual = 0, cSick = 0, cEarned = 0, cHalf = 0, cLop = 0;
    final dayStatuses = <int, CalendarDayStatus>{};
    for (var day = 1; day <= daysInMonth; day++) {
      final dt = DateTime(year, month, day);
      final st = resolveDayStatus(date: dt, emp: emp, referenceNow: now);
      dayStatuses[day] = st;
      switch (st) {
        case CalendarDayStatus.present: cPresent++; break;
        case CalendarDayStatus.absent: cAbsent++; break;
        case CalendarDayStatus.casual: cCasual++; break;
        case CalendarDayStatus.sick: cSick++; break;
        case CalendarDayStatus.earned: cEarned++; break;
        case CalendarDayStatus.halfDay: cHalf++; break;
        case CalendarDayStatus.lossOfPay: cLop++; break;
        default: break;
      }
    }

    final selKey = _ymd(selectedDate);
    final selSessions = emp.sessionsOn(selKey);
    final selStatus = resolveDayStatus(date: selectedDate, emp: emp, referenceNow: now);
    final selOverride = emp.overrideFor(selKey);
    final selWeekday = _weekdaysFull[selectedDate.weekday - 1];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        Panel(
          radius: 22,
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: (open != null ? const Color(0xFF059669) : C.orange).withValues(alpha: .14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  open != null ? Icons.verified_user_outlined : Icons.fingerprint,
                  color: open != null ? const Color(0xFF059669) : C.orange,
                  size: 26,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(dateText(now), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  Text(
                    open != null
                        ? 'Checked in at ${clockText(open.inMs)}'
                        : (!canIn ? 'Punch in closed after 6:00 PM' : 'Not checked in'),
                    style: TextStyle(color: open != null ? const Color(0xFF059669) : C.mute, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(durText(workedToday), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                Text('worked today', style: TextStyle(color: C.mute, fontSize: 11.5)),
              ]),
            ]),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: busy ? null : (open != null ? _checkOut : (canIn ? _checkIn : null)),
              icon: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(open != null ? Icons.logout_rounded : Icons.login_rounded, size: 20),
              label: Text(
                open != null ? 'Check Out' : (canIn ? 'Check In' : 'Punch In Not Available (After 6 PM)'),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: open != null ? const Color(0xFFDC2626) : (canIn ? const Color(0xFF059669) : C.mute),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
            if (msg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(msg, style: TextStyle(color: err ? C.red : const Color(0xFF059669), fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        Panel(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
          child: Column(children: [
            Row(children: [
              IconButton(onPressed: () => setState(() => viewMonth = DateTime(year, month - 1, 1)), icon: const Icon(Icons.chevron_left)),
              Expanded(child: Text('${_monthsFull[month - 1]} $year', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              IconButton(onPressed: () => setState(() => viewMonth = DateTime(year, month + 1, 1)), icon: const Icon(Icons.chevron_right)),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Text(
                    const ['S', 'M', 'T', 'W', 'T', 'F', 'S'][i],
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: i == 0 ? const Color(0xFFDC2626) : C.mute),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, mainAxisSpacing: 6, crossAxisSpacing: 6, childAspectRatio: 1.05),
              itemCount: firstWeekdaySun0 + daysInMonth,
              itemBuilder: (context, idx) {
                if (idx < firstWeekdaySun0) return const SizedBox.shrink();
                final day = idx - firstWeekdaySun0 + 1;
                final dt = DateTime(year, month, day);
                final st = dayStatuses[day] ?? CalendarDayStatus.none;
                final isSelected = dt.year == selectedDate.year && dt.month == selectedDate.month && dt.day == selectedDate.day;
                final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
                final isSun = dt.weekday == DateTime.sunday;
                final filled = st != CalendarDayStatus.none && st != CalendarDayStatus.weeklyOff;
                final bg = filled ? _statusColor(st) : Colors.transparent;
                final fg = filled ? Colors.white : (isSun ? const Color(0xFFDC2626) : C.text);
                return GestureDetector(
                  onTap: () => setState(() => selectedDate = dt),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(12),
                      border: isSelected ? Border.all(color: C.orange, width: 2.2) : (isToday && !filled ? Border.all(color: C.line, width: 1.4) : null),
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text('$day', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: fg)),
                      if (isToday) Container(width: 4, height: 4, margin: const EdgeInsets.only(top: 1), decoration: BoxDecoration(shape: BoxShape.circle, color: filled ? Colors.white : C.orange)),
                    ]),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                _legendItem(const Color(0xFF059669), 'Present', cPresent),
                _legendItem(const Color(0xFFDC2626), 'Absent', cAbsent),
                _legendItem(const Color(0xFF2563EB), 'Casual', cCasual),
                _legendItem(const Color(0xFF7C3AED), 'Sick', cSick),
                _legendItem(const Color(0xFF0D9488), 'Earned', cEarned),
                _legendItem(const Color(0xFFEA580C), 'Half day', cHalf),
                _legendItem(const Color(0xFFDB2777), 'Loss of pay', cLop),
              ],
            ),
          ]),
        ),
        const SizedBox(height: 14),
        Panel(
          radius: 20,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('$selWeekday, ${dateText(selectedDate)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: _statusColor(selStatus).withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
                child: Text(calendarStatusLabel(selStatus), style: TextStyle(color: _statusColor(selStatus), fontWeight: FontWeight.w800, fontSize: 11.5)),
              ),
            ]),
            if (selOverride != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: C.chipBlue, borderRadius: BorderRadius.circular(12)),
                child: Text(
                  'Admin approved as ${calendarStatusLabel(selStatus)}${selOverride.note.isNotEmpty ? ' · ${selOverride.note}' : ''}',
                  style: TextStyle(color: C.blue, fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (selSessions.isEmpty)
              Text(selKey == todayKey ? 'No check-in yet today.' : 'No punch-in / punch-out recorded on this date.', style: TextStyle(color: C.mute, fontSize: 13))
            else ...[
              Row(children: [
                Text('Total worked: ${durText(emp.workedOn(selKey))}', style: TextStyle(color: C.sky, fontWeight: FontWeight.w800, fontSize: 13)),
                const Spacer(),
                Text('${selSessions.length} session(s)', style: TextStyle(color: C.mute, fontSize: 12, fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 8),
              for (final a in selSessions.reversed) _SessionRow(a: a),
            ],
          ]),
        ),
      ],
    );
  }

  Widget _legendItem(Color color, String label, int count) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 11, height: 11, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4))),
          const SizedBox(width: 5),
          Text('$label ', style: TextStyle(color: C.mute, fontSize: 12, fontWeight: FontWeight.w600)),
          Text('$count', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
        ],
      );
}

class _SessionRow extends StatelessWidget {
  final Attendance a;
  const _SessionRow({required this.a});
  @override
  Widget build(BuildContext context) {
    final img = photoImage(a.photo);
    final ot = computeSessionOvertimeHours(a);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.line)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        GestureDetector(
          onTap: img == null ? null : () => showDialog<void>(context: context, builder: (_) => Dialog(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: Image(image: img, fit: BoxFit.contain)))),
          child: CircleAvatar(radius: 20, backgroundColor: C.bg, backgroundImage: img, child: img == null ? Icon(a.inOffice ? Icons.business : Icons.person_pin_circle_outlined, color: C.mute, size: 20) : null),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('In: ${clockText(a.inMs)}  ·  Out: ${a.outMs == null ? 'Pending' : clockText(a.outMs!)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              Tag(a.inOffice ? 'Office' : 'Field', a.inOffice ? C.green : C.amber),
            ]),
            const SizedBox(height: 3),
            Text(
              'In GPS: ${a.lat.toStringAsFixed(5)}, ${a.lng.toStringAsFixed(5)}'
              '${a.outLat != null && a.outLng != null ? ' · Out GPS: ${a.outLat!.toStringAsFixed(5)}, ${a.outLng!.toStringAsFixed(5)}' : ''}',
              style: TextStyle(color: C.mute, fontSize: 11.5),
            ),
            if (ot > 0.05)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('Extra hours (outside 9 AM–6 PM): ${ot.toStringAsFixed(1)}h', style: const TextStyle(color: Color(0xFF0D9488), fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
        Text(durText(a.worked), style: TextStyle(color: C.mute, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

const _leaveTypes = ['Casual leave', 'Sick leave', 'Earned leave', 'Half day', 'Loss of pay'];

class _LeavesTab extends StatefulWidget {
  final AppState state;
  const _LeavesTab({required this.state});
  @override
  State<_LeavesTab> createState() => _LeavesTabState();
}

class _LeavesTabState extends State<_LeavesTab> {
  String type = _leaveTypes.first;
  DateTime from = DateTime.now();
  DateTime to = DateTime.now();
  final reason = TextEditingController();
  String error = '';
  EmpData get emp => widget.state.emp;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  Future<void> _pick(bool isFrom) async {
    final d = await showDatePicker(
      context: context,
      initialDate: isFrom ? from : to,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d == null) return;
    setState(() {
      if (isFrom) {
        from = d;
        if (to.isBefore(from)) to = from;
      } else {
        to = d;
        if (to.isBefore(from)) from = to;
      }
    });
  }

  void _apply(LeaveBalanceSummary bal) {
    if (reason.text.trim().isEmpty) {
      setState(() => error = 'Write the reason for the leave.');
      return;
    }
    final reqDays = type == 'Half day' ? 1 : (to.difference(from).inDays.abs() + 1);
    if (type == 'Casual leave' && reqDays > bal.casualAvailable) {
      setState(() => error = 'Only ${bal.casualAvailable} Casual leave day(s) available (carries forward Jan–Dec).');
      return;
    }
    if (type == 'Sick leave' && reqDays > bal.sickAvailable) {
      setState(() => error = 'Only ${bal.sickAvailable} Sick leave day(s) available this month (does not carry forward).');
      return;
    }
    if (type == 'Earned leave' && reqDays > bal.earnedAvailable) {
      setState(() => error = 'Only ${bal.earnedAvailable} Earned leave day(s) available (24 overtime hrs = 1 EL).');
      return;
    }
    emp.addLeave(LeaveReq(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      type: type,
      from: _ymd(from),
      to: type == 'Half day' ? _ymd(from) : _ymd(to),
      reason: reason.text.trim(),
      createdMs: DateTime.now().millisecondsSinceEpoch,
    ));
    reason.clear();
    setState(() => error = '');
    toast(context, 'Leave request submitted');
  }

  Color _statusColor(String s) => s == 'Approved' ? C.green : (s == 'Rejected' || s == 'Cancelled' ? C.red : C.amber);

  Widget _balCard(String title, String big, String sub, Color accent) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: accent.withValues(alpha: .35))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 12)),
            const SizedBox(height: 4),
            Text(big, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(color: C.mute, fontSize: 10.5, height: 1.25)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final bal = computeLeaveBalances(emp);
    final remOt = bal.overtimeHours % kEarnedLeaveOvertimeHours;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(children: [
          _balCard('Casual (CL)', '${bal.casualAvailable}/${bal.casualAccrued}', '1/mo · Jan–Dec carry forward', const Color(0xFF2563EB)),
          const SizedBox(width: 8),
          _balCard('Sick (SL)', '${bal.sickAvailable}/1', '1/mo · No carry forward', const Color(0xFF7C3AED)),
          const SizedBox(width: 8),
          _balCard('Earned (EL)', '${bal.earnedAvailable}', '${remOt.toStringAsFixed(1)}/24h extra hrs', const Color(0xFF0D9488)),
        ]),
        const SizedBox(height: 12),
        SectionCard(
          icon: Icons.event_busy_outlined,
          title: 'Apply for leave',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DropdownButtonFormField<String>(
              initialValue: type,
              isExpanded: true,
              decoration: plainField(),
              items: [for (final t in _leaveTypes) DropdownMenuItem(value: t, child: Text(t))],
              onChanged: (v) => setState(() => type = v ?? type),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _DateBox(label: type == 'Half day' ? 'Date' : 'From', value: from, onTap: () => _pick(true))),
              if (type != 'Half day') ...[
                const SizedBox(width: 10),
                Expanded(child: _DateBox(label: 'To', value: to, onTap: () => _pick(false))),
              ],
            ]),
            const SizedBox(height: 10),
            TextField(controller: reason, maxLines: 2, decoration: plainField(error: error.isEmpty ? null : error).copyWith(hintText: 'Reason')),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _apply(bal),
              icon: const Icon(Icons.send_outlined, size: 18),
              label: const Text('Submit leave request', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: C.orange, foregroundColor: Colors.white),
            ),
            const SizedBox(height: 6),
            Text('Office hours: 9:00 AM – 6:00 PM · After 1:00 PM = Half day · Extra hours beyond office time earn 1 EL per 24 hrs.', style: TextStyle(color: C.mute, fontSize: 11.5)),
          ]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 8), child: Text('My requests', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5))),
        if (emp.leaves.isEmpty) Panel(child: Text('No leave requests yet.', style: TextStyle(color: C.mute))),
        for (final l in emp.leaves)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Panel(
              radius: 18,
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(l.type, style: const TextStyle(fontWeight: FontWeight.w800))),
                  Tag(l.status, _statusColor(l.status)),
                ]),
                const SizedBox(height: 4),
                Text('${l.from == l.to ? l.from : '${l.from} to ${l.to}'} · ${l.days} day${l.days == 1 ? '' : 's'}', style: TextStyle(color: C.mute, fontSize: 12)),
                const SizedBox(height: 4),
                Text(l.reason, style: const TextStyle(fontSize: 13)),
                if (l.status == 'Pending')
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(onPressed: () => emp.cancelLeave(l.id), style: TextButton.styleFrom(foregroundColor: C.red), child: const Text('Cancel request')),
                  ),
              ]),
            ),
          ),
      ],
    );
  }
}

class _ToursTab extends StatefulWidget {
  final AppState state;
  const _ToursTab({required this.state});
  @override
  State<_ToursTab> createState() => _ToursTabState();
}

class _ToursTabState extends State<_ToursTab> {
  DateTime date = DateTime.now();
  final site = TextEditingController();
  final km = TextEditingController();
  final notes = TextEditingController();
  String proofPhoto = '';
  bool uploadingProof = false;
  String error = '';

  AppState get s => widget.state;
  EmpData get emp => s.emp;

  @override
  void dispose() {
    site.dispose();
    km.dispose();
    notes.dispose();
    super.dispose();
  }

  double get _kmVal => math.max(0.0, double.tryParse(km.text.trim()) ?? 0.0);
  double get _calcAmount => _kmVal * kDefaultTourRatePerKm;

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime.now().subtract(const Duration(days: 120)),
      lastDate: DateTime.now().add(const Duration(days: 7)),
    );
    if (d != null) setState(() => date = d);
  }

  Future<void> _pickProof(ImageSource src) async {
    setState(() {
      uploadingProof = true;
      error = '';
    });
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 1200, imageQuality: 78);
      if (x == null) return;
      final saved = await MediaCacheService.cacheCapturedImage(
        file: x,
        id: 'tour_proof_${DateTime.now().millisecondsSinceEpoch}',
        category: 'tour_bill',
        ownerMobile: s.loginMobile,
        serverBaseUrl: OrgSyncService.resolveEffectiveServerUrl(s.prefs.backendUrl),
        authRole: s.role?.name ?? '',
        ticketHash: s.syncTicketHash,
      );
      if (mounted) setState(() => proofPhoto = saved);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not attach proof photo. Allow Camera / Photos permission.');
    } finally {
      if (mounted) setState(() => uploadingProof = false);
    }
  }

  void _openProofMenu() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take proof photo (odometer / receipt)'), onTap: () { Navigator.pop(ctx); _pickProof(ImageSource.camera); }),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose proof from gallery'), onTap: () { Navigator.pop(ctx); _pickProof(ImageSource.gallery); }),
        ]),
      ),
    );
  }

  void _add() {
    if (site.text.trim().isEmpty) { setState(() => error = 'Enter the place or site visited.'); return; }
    if (_kmVal <= 0) { setState(() => error = 'Enter valid distance travelled in km.'); return; }
    if (proofPhoto.isEmpty) { setState(() => error = 'Proof photo is required before adding a tour bill.'); return; }
    emp.addTour(TourBill(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      date: _ymd(date),
      site: site.text.trim(),
      category: 'Site Travel (Rs. 3/km)',
      km: _kmVal,
      amount: _calcAmount,
      ratePerKm: kDefaultTourRatePerKm,
      proofPhoto: proofPhoto,
      notes: notes.text.trim(),
    ));
    site.clear();
    km.clear();
    notes.clear();
    setState(() {
      proofPhoto = '';
      error = '';
    });
    toast(context, 'Tour bill added with proof');
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final ym = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final monthBills = emp.tours.where((t) => t.date.startsWith(ym)).toList();
    final monthRs = monthBills.fold<double>(0, (a, t) => a + t.amount);
    final monthKm = monthBills.fold<double>(0, (a, t) => a + t.km);
    final proofImg = photoImage(proofPhoto);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.orange.withValues(alpha: .5))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('This month', style: TextStyle(color: C.mute, fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('Rs. ${groupIndian(monthRs)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
              ]),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Distance this month', style: TextStyle(color: C.mute, fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('${fmt1(monthKm).replaceAll('.0', '')} km', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19)),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        SectionCard(
          icon: Icons.receipt_long_outlined,
          title: 'Add tour bill',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _DateBox(label: 'Date', value: date, onTap: _pickDate),
            const SizedBox(height: 10),
            TextField(controller: site, textCapitalization: TextCapitalization.words, decoration: plainField().copyWith(hintText: 'Place / site visited')),
            const SizedBox(height: 10),
            TextField(controller: km, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: plainField().copyWith(hintText: 'Distance travelled (km)')),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: C.orange.withValues(alpha: .1), borderRadius: BorderRadius.circular(14), border: Border.all(color: C.orange.withValues(alpha: .35))),
              child: Row(children: [
                Icon(Icons.calculate_outlined, color: C.orange, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text('${fmt1(_kmVal).replaceAll('.0', '')} km x Rs. ${kDefaultTourRatePerKm.round()} per km', style: TextStyle(color: C.mute, fontWeight: FontWeight.w700, fontSize: 13))),
                Text('Rs. ${groupIndian(_calcAmount)}', style: TextStyle(color: C.orange, fontWeight: FontWeight.w800, fontSize: 16)),
              ]),
            ),
            const SizedBox(height: 12),
            Text('Proof (required)', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5)),
            const SizedBox(height: 8),
            Row(children: [
              GestureDetector(
                onTap: uploadingProof ? null : _openProofMenu,
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(16), border: Border.all(color: proofPhoto.isNotEmpty ? C.green : C.line, width: 1.5)),
                  child: uploadingProof
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                      : (proofImg != null
                          ? ClipRRect(borderRadius: BorderRadius.circular(14), child: Image(image: proofImg, fit: BoxFit.cover))
                          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(Icons.add_a_photo_outlined, color: C.sky, size: 26),
                              const SizedBox(height: 6),
                              Text('Add proof', style: TextStyle(color: C.sky, fontWeight: FontWeight.w700, fontSize: 11.5)),
                            ])),
                ),
              ),
              if (proofPhoto.isNotEmpty) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Proof photo attached', style: TextStyle(color: C.green, fontWeight: FontWeight.w800, fontSize: 13)),
                    const SizedBox(height: 4),
                    Wrap(spacing: 8, children: [
                      OutlinedButton(onPressed: _openProofMenu, child: const Text('Change')),
                      TextButton(onPressed: () => setState(() => proofPhoto = ''), style: TextButton.styleFrom(foregroundColor: C.red), child: const Text('Remove')),
                    ]),
                  ]),
                ),
              ],
            ]),
            const SizedBox(height: 10),
            TextField(controller: notes, decoration: plainField(error: error.isEmpty ? null : error).copyWith(hintText: 'Notes (optional)')),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add, size: 20),
              label: const Text('Add bill', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: C.orange, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            ),
          ]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(4, 6, 4, 8), child: Text('My bills', style: TextStyle(color: C.mute, fontWeight: FontWeight.w800, fontSize: 12.5))),
        if (emp.tours.isEmpty) Panel(child: Text('No tour bills yet.', style: TextStyle(color: C.mute))),
        for (final t in emp.tours)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Panel(
              radius: 18,
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
              child: Row(children: [
                if (photoImage(t.proofPhoto) != null) ...[
                  GestureDetector(
                    onTap: () => showDialog<void>(context: context, builder: (_) => Dialog(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: Image(image: photoImage(t.proofPhoto)!, fit: BoxFit.contain)))),
                    child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image(image: photoImage(t.proofPhoto)!, width: 46, height: 46, fit: BoxFit.cover)),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.site, style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text('${t.date} · ${fmt1(t.km).replaceAll('.0', '')} km × Rs. ${t.ratePerKm.round()}/km', style: TextStyle(color: C.mute, fontSize: 12)),
                    if (t.notes.isNotEmpty) Text(t.notes, style: TextStyle(color: C.mute, fontSize: 12)),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('Rs. ${groupIndian(t.amount)}', style: TextStyle(color: C.orange, fontWeight: FontWeight.w800)),
                  Tag(t.status, t.status == 'Approved' ? C.green : (t.status == 'Rejected' ? C.red : C.sky)),
                ]),
                IconButton(onPressed: () => emp.removeTour(t.id), icon: Icon(Icons.delete_outline, color: C.red, size: 20)),
              ]),
            ),
          ),
      ],
    );
  }
}

class _DateBox extends StatelessWidget {
  final String label;
  final DateTime value;
  final VoidCallback onTap;
  const _DateBox({required this.label, required this.value, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: C.card2, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.line)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: C.mute, fontSize: 11, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(dateText(value), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
            ]),
          ),
          Icon(Icons.calendar_today_outlined, size: 18, color: C.mute),
        ]),
      ),
    );
  }
}

/// Backward-compatible alias.
typedef EmpAttendancePage = AttendancePage;
