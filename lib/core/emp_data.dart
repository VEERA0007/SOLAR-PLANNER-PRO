import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

String dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String clockText(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${h.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

String dateText(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day.toString().padLeft(2, '0')} ${m[d.month - 1]} ${d.year}';
}

/// One check-in / check-out session. A day can hold several sessions, so after a
/// check-out the employee can check in again.
class Attendance {
  final String id;
  final String day;
  final int inMs;
  int? outMs;
  final bool inOffice;
  final double distanceM; // distance to the office at check-in, -1 when no office is set
  final double lat, lng;
  final String photo; // live camera photo (empty for Office Check In)
  double? outLat, outLng;

  Attendance({
    required this.id,
    required this.day,
    required this.inMs,
    this.outMs,
    required this.inOffice,
    required this.distanceM,
    required this.lat,
    required this.lng,
    this.photo = '',
    this.outLat,
    this.outLng,
  });

  Duration get worked => Duration(milliseconds: (outMs ?? DateTime.now().millisecondsSinceEpoch) - inMs);

  Map<String, dynamic> toJson() => {
        'id': id, 'day': day, 'inMs': inMs, 'outMs': outMs, 'inOffice': inOffice, 'distanceM': distanceM,
        'lat': lat, 'lng': lng, 'photo': photo, 'outLat': outLat, 'outLng': outLng,
      };

  factory Attendance.fromJson(Map<String, dynamic> j) => Attendance(
        id: (j['id'] as String?) ?? '',
        day: (j['day'] as String?) ?? '',
        inMs: (j['inMs'] as num?)?.toInt() ?? 0,
        outMs: (j['outMs'] as num?)?.toInt(),
        inOffice: (j['inOffice'] as bool?) ?? false,
        distanceM: (j['distanceM'] as num?)?.toDouble() ?? -1,
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        photo: (j['photo'] as String?) ?? '',
        outLat: (j['outLat'] as num?)?.toDouble(),
        outLng: (j['outLng'] as num?)?.toDouble(),
      );
}

class LeaveReq {
  final String id, type, from, to, reason;
  String status;
  final int createdMs;
  LeaveReq({required this.id, required this.type, required this.from, required this.to, required this.reason, this.status = 'Pending', required this.createdMs});

  int get days {
    final a = DateTime.tryParse(from), b = DateTime.tryParse(to);
    if (a == null || b == null) return 1;
    return b.difference(a).inDays.abs() + 1;
  }

  Map<String, dynamic> toJson() => {'id': id, 'type': type, 'from': from, 'to': to, 'reason': reason, 'status': status, 'createdMs': createdMs};
  factory LeaveReq.fromJson(Map<String, dynamic> j) => LeaveReq(
        id: (j['id'] as String?) ?? '',
        type: (j['type'] as String?) ?? 'Casual leave',
        from: (j['from'] as String?) ?? '',
        to: (j['to'] as String?) ?? '',
        reason: (j['reason'] as String?) ?? '',
        status: (j['status'] as String?) ?? 'Pending',
        createdMs: (j['createdMs'] as num?)?.toInt() ?? 0,
      );
}

class TourBill {
  final String id, date, site, category, notes;
  final double km, amount;
  String status;
  TourBill({required this.id, required this.date, required this.site, required this.category, required this.km, required this.amount, this.notes = '', this.status = 'Submitted'});

  Map<String, dynamic> toJson() => {'id': id, 'date': date, 'site': site, 'category': category, 'km': km, 'amount': amount, 'notes': notes, 'status': status};
  factory TourBill.fromJson(Map<String, dynamic> j) => TourBill(
        id: (j['id'] as String?) ?? '',
        date: (j['date'] as String?) ?? '',
        site: (j['site'] as String?) ?? '',
        category: (j['category'] as String?) ?? 'Travel / fuel',
        km: (j['km'] as num?)?.toDouble() ?? 0,
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
        notes: (j['notes'] as String?) ?? '',
        status: (j['status'] as String?) ?? 'Submitted',
      );
}

const List<String> kLeadStages = ['New', 'Site survey', 'Quotation sent', 'Negotiation', 'Won', 'Lost'];

class Lead {
  final String id;
  String name, mobile, address, source, stage, notes;
  double kwp;
  final int createdMs;
  int updatedMs;
  Lead({
    required this.id,
    required this.name,
    required this.mobile,
    this.address = '',
    this.source = 'Walk-in',
    this.stage = 'New',
    this.notes = '',
    this.kwp = 0,
    required this.createdMs,
    int? updatedMs,
  }) : updatedMs = updatedMs ?? createdMs;

  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'mobile': mobile, 'address': address, 'source': source, 'stage': stage,
        'notes': notes, 'kwp': kwp, 'createdMs': createdMs, 'updatedMs': updatedMs,
      };
  factory Lead.fromJson(Map<String, dynamic> j) => Lead(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        mobile: (j['mobile'] as String?) ?? '',
        address: (j['address'] as String?) ?? '',
        source: (j['source'] as String?) ?? 'Walk-in',
        stage: (j['stage'] as String?) ?? 'New',
        notes: (j['notes'] as String?) ?? '',
        kwp: (j['kwp'] as num?)?.toDouble() ?? 0,
        createdMs: (j['createdMs'] as num?)?.toInt() ?? 0,
        updatedMs: (j['updatedMs'] as num?)?.toInt(),
      );
}

/// A quotation that was generated, kept so it can be downloaded again.
class QuoteRec {
  final String id, number, title, customer, mobile, place;
  final double kwp, net;
  final int createdMs;
  final Map<String, dynamic> data; // the full quotation input

  QuoteRec({required this.id, required this.number, required this.title, required this.customer, required this.mobile, required this.place, required this.kwp, required this.net, required this.createdMs, required this.data});

  Map<String, dynamic> toJson() => {
        'id': id, 'number': number, 'title': title, 'customer': customer, 'mobile': mobile, 'place': place,
        'kwp': kwp, 'net': net, 'createdMs': createdMs, 'data': data,
      };
  factory QuoteRec.fromJson(Map<String, dynamic> j) => QuoteRec(
        id: (j['id'] as String?) ?? '',
        number: (j['number'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        customer: (j['customer'] as String?) ?? '',
        mobile: (j['mobile'] as String?) ?? '',
        place: (j['place'] as String?) ?? '',
        kwp: (j['kwp'] as num?)?.toDouble() ?? 0,
        net: (j['net'] as num?)?.toDouble() ?? 0,
        createdMs: (j['createdMs'] as num?)?.toInt() ?? 0,
        data: ((j['data'] as Map?) ?? const {}).cast<String, dynamic>(),
      );
}

/// Everything an employee records in the app. It is kept on this phone only.
class EmpData extends ChangeNotifier {
  SharedPreferences? _p;
  List<Attendance> attendance = [];
  List<LeaveReq> leaves = [];
  List<TourBill> tours = [];
  List<Lead> leads = [];
  List<QuoteRec> quotes = [];
  String photo = ''; // profile picture (file path, or a data: URL on the web)
  double? officeLat, officeLng;
  int quoteSeq = 0;

  List<T> _list<T>(String k, T Function(Map<String, dynamic>) f) {
    final s = _p?.getString(k);
    if (s == null) return [];
    try {
      final v = jsonDecode(s);
      if (v is List) return v.whereType<Map>().map((e) => f(e.cast<String, dynamic>())).toList();
    } catch (_) {}
    return [];
  }

  void load(SharedPreferences p) {
    _p = p;
    attendance = _list('emp_att', Attendance.fromJson);
    leaves = _list('emp_leaves', LeaveReq.fromJson);
    tours = _list('emp_tours', TourBill.fromJson);
    leads = _list('emp_leads', Lead.fromJson);
    quotes = _list('emp_quotes', QuoteRec.fromJson);
    photo = p.getString('emp_photo') ?? '';
    officeLat = p.getDouble('emp_office_lat');
    officeLng = p.getDouble('emp_office_lng');
    quoteSeq = p.getInt('emp_quote_seq') ?? 0;
    notifyListeners();
  }

  void _put(String k, Object v) => _p?.setString(k, jsonEncode(v));

  // ---------- attendance ----------
  Attendance? get open {
    for (final a in attendance) {
      if (a.outMs == null) return a;
    }
    return null;
  }

  List<Attendance> sessionsOn(String day) => attendance.where((a) => a.day == day).toList();

  Duration workedOn(String day) => sessionsOn(day).fold(Duration.zero, (t, a) => t + a.worked);

  void addAttendance(Attendance a) {
    attendance.insert(0, a);
    if (attendance.length > 400) attendance = attendance.sublist(0, 400);
    _put('emp_att', attendance.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  /// Closes the open session. Returns false when nobody is checked in.
  bool checkOut({double? lat, double? lng}) {
    final a = open;
    if (a == null) return false;
    a.outMs = DateTime.now().millisecondsSinceEpoch;
    a.outLat = lat;
    a.outLng = lng;
    _put('emp_att', attendance.map((e) => e.toJson()).toList());
    notifyListeners();
    return true;
  }

  // ---------- leaves ----------
  void addLeave(LeaveReq l) {
    leaves.insert(0, l);
    _put('emp_leaves', leaves.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  void cancelLeave(String id) {
    for (final l in leaves) {
      if (l.id == id && l.status == 'Pending') l.status = 'Cancelled';
    }
    _put('emp_leaves', leaves.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  // ---------- tour bills ----------
  void addTour(TourBill t) {
    tours.insert(0, t);
    _put('emp_tours', tours.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  void removeTour(String id) {
    tours.removeWhere((e) => e.id == id);
    _put('emp_tours', tours.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  // ---------- leads ----------
  void saveLeads() {
    _put('emp_leads', leads.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  void upsertLead(Lead l) {
    final i = leads.indexWhere((e) => e.id == l.id);
    l.updatedMs = DateTime.now().millisecondsSinceEpoch;
    if (i >= 0) {
      leads[i] = l;
    } else {
      leads.insert(0, l);
    }
    saveLeads();
  }

  void removeLead(String id) {
    leads.removeWhere((e) => e.id == id);
    saveLeads();
  }

  // ---------- quotations ----------
  String nextQuoteNumber() {
    quoteSeq += 1;
    _p?.setInt('emp_quote_seq', quoteSeq);
    final d = DateTime.now();
    return 'GS-${d.year}${d.month.toString().padLeft(2, '0')}-${quoteSeq.toString().padLeft(3, '0')}';
  }

  void addQuote(QuoteRec q) {
    quotes.removeWhere((e) => e.id == q.id);
    quotes.insert(0, q);
    if (quotes.length > 200) quotes = quotes.sublist(0, 200);
    _put('emp_quotes', quotes.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  void removeQuote(String id) {
    quotes.removeWhere((e) => e.id == id);
    _put('emp_quotes', quotes.map((e) => e.toJson()).toList());
    notifyListeners();
  }

  // ---------- profile photo / office ----------
  void setPhoto(String v) {
    photo = v;
    _p?.setString('emp_photo', v);
    notifyListeners();
  }

  void setOffice(double lat, double lng) {
    officeLat = lat;
    officeLng = lng;
    _p?.setDouble('emp_office_lat', lat);
    _p?.setDouble('emp_office_lng', lng);
    notifyListeners();
  }

  Future<void> clearAll() async {
    attendance = [];
    leaves = [];
    tours = [];
    leads = [];
    quotes = [];
    photo = '';
    officeLat = null;
    officeLng = null;
    quoteSeq = 0;
    notifyListeners();
  }
}
