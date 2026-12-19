import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import 'accounts.dart';
import 'backend_service.dart';
import 'emp_data.dart';
import 'firebase_auth_service.dart';
import 'firebase_config.dart';
import 'service_data.dart';

enum FirebaseOperationType { create, update, delete, list, get, write }

class FirestoreErrorInfo {
  final String error;
  final FirebaseOperationType operationType;
  final String path;
  final String? userId;
  final String? email;
  final bool? emailVerified;

  const FirestoreErrorInfo({
    required this.error,
    required this.operationType,
    required this.path,
    this.userId,
    this.email,
    this.emailVerified,
  });

  Map<String, dynamic> toJson() => {
        'error': error,
        'operationType': operationType.name,
        'path': path,
        'authInfo': {
          'userId': userId,
          'email': email,
          'emailVerified': emailVerified,
        },
      };

  String toJsonString() => jsonEncode(toJson());
}

class FirebaseCloudSyncResult {
  final bool ok;
  final int pushedCount;
  final int pulledCount;
  final int failedCount;
  final String summary;

  const FirebaseCloudSyncResult({
    required this.ok,
    required this.pushedCount,
    required this.pulledCount,
    required this.failedCount,
    required this.summary,
  });
}

/// Direct Firebase Firestore integration for SOLAR PLANNER PRO.
/// Targets the exact same Enterprise Firestore database as SOLAR PLANNER
/// (`ai-studio-solarplant-474531b1-5b82-4e28-ba32-abbcb4263731`), strictly enforcing
/// every schema limit, enum, ownerId, and server `REQUEST_TIME` timestamp rule
/// defined in `firestore.rules`.
class FirebaseService {
  static const int _kQueryLimit = 100;
  static const int _kMaxPushPerCollection = 40;

  // ---------- Pure-Dart SHA-256 (matches Web Crypto API for auth_login_tickets) ----------

  static const List<int> _kSha256K = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  static int _rotr(int x, int n) => ((x & 0xffffffff) >> n) | ((x << (32 - n)) & 0xffffffff);

  static String sha256Hex(String input) {
    final bytes = utf8.encode(input);
    final bitLen = bytes.length * 8;
    final padded = <int>[...bytes, 0x80];
    while ((padded.length % 64) != 56) {
      padded.add(0);
    }
    for (var i = 7; i >= 0; i--) {
      padded.add((bitLen >> (i * 8)) & 0xff);
    }

    var h0 = 0x6a09e667;
    var h1 = 0xbb67ae85;
    var h2 = 0x3c6ef372;
    var h3 = 0xa54ff53a;
    var h4 = 0x510e527f;
    var h5 = 0x9b05688c;
    var h6 = 0x1f83d9ab;
    var h7 = 0x5be0cd19;

    final w = List<int>.filled(64, 0);
    for (var chunk = 0; chunk < padded.length; chunk += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = ((padded[chunk + i * 4] << 24) |
                (padded[chunk + i * 4 + 1] << 16) |
                (padded[chunk + i * 4 + 2] << 8) |
                padded[chunk + i * 4 + 3]) &
            0xffffffff;
      }
      for (var i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ ((w[i - 15] & 0xffffffff) >> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ ((w[i - 2] & 0xffffffff) >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final t1 = (h + s1 + ch + _kSha256K[i] + w[i]) & 0xffffffff;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final t2 = (s0 + maj) & 0xffffffff;
        h = g;
        g = f;
        f = e;
        e = (d + t1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) & 0xffffffff;
      }
      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }

    String hex8(int v) => (v & 0xffffffff).toRadixString(16).padLeft(8, '0');
    return '${hex8(h0)}${hex8(h1)}${hex8(h2)}${hex8(h3)}${hex8(h4)}${hex8(h5)}${hex8(h6)}${hex8(h7)}';
  }

  /// Ticket hash formula matching SOLAR PLANNER's `auth_login_tickets` collection.
  static String buildTicketHash({
    required UserRole role,
    required String mobile,
    required String pin,
  }) {
    final cleanMobile = normalizeMobile(mobile);
    final cleanPin = onlyDigits(pin);
    return sha256Hex('gensolar-v1:${role.name}:$cleanMobile:$cleanPin');
  }

  // ---------- Firestore REST Encoding / Decoding ----------

  static Map<String, dynamic> toFirestoreValue(dynamic value) {
    if (value == null) return const {'nullValue': null};
    if (value is bool) return {'booleanValue': value};
    if (value is int) return {'integerValue': value.toString()};
    if (value is double) {
      if (value.isNaN || value.isInfinite) return const {'doubleValue': 0.0};
      return {'doubleValue': value};
    }
    if (value is num) return {'doubleValue': value.toDouble()};
    if (value is String) return {'stringValue': value};
    if (value is List) {
      return {
        'arrayValue': {
          'values': value.map(toFirestoreValue).toList(),
        },
      };
    }
    if (value is Map) {
      final fields = <String, dynamic>{};
      value.forEach((k, v) {
        if (v != null) fields[k.toString()] = toFirestoreValue(v);
      });
      return {
        'mapValue': {'fields': fields},
      };
    }
    return {'stringValue': value.toString()};
  }

  static Map<String, dynamic> mapToFields(Map<String, dynamic> map) {
    final out = <String, dynamic>{};
    map.forEach((k, v) {
      if (v != null) out[k] = toFirestoreValue(v);
    });
    return out;
  }

  static dynamic decodeFirestoreValue(dynamic raw) {
    if (raw is! Map) return null;
    if (raw.containsKey('stringValue')) return raw['stringValue']?.toString() ?? '';
    if (raw.containsKey('booleanValue')) return raw['booleanValue'] == true;
    if (raw.containsKey('integerValue')) return int.tryParse(raw['integerValue'].toString()) ?? 0;
    if (raw.containsKey('doubleValue')) return (raw['doubleValue'] as num?)?.toDouble() ?? 0.0;
    if (raw.containsKey('timestampValue')) return raw['timestampValue']?.toString() ?? '';
    if (raw.containsKey('nullValue')) return null;
    if (raw.containsKey('arrayValue')) {
      final arr = raw['arrayValue'];
      if (arr is Map && arr['values'] is List) {
        return (arr['values'] as List).map(decodeFirestoreValue).toList();
      }
      return <dynamic>[];
    }
    if (raw.containsKey('mapValue')) {
      final mv = raw['mapValue'];
      if (mv is Map && mv['fields'] is Map) {
        return fieldsToMap((mv['fields'] as Map).cast<String, dynamic>());
      }
      return <String, dynamic>{};
    }
    return null;
  }

  static Map<String, dynamic> fieldsToMap(Map<String, dynamic> fields) {
    final out = <String, dynamic>{};
    fields.forEach((k, v) {
      out[k] = decodeFirestoreValue(v);
    });
    return out;
  }

  static FirestoreErrorInfo logFirestoreError({
    required FirebaseOperationType operationType,
    required String path,
    required Object error,
    FirebaseAuthUser? user,
  }) {
    final info = FirestoreErrorInfo(
      error: error.toString(),
      operationType: operationType,
      path: path,
      userId: user?.uid,
      email: user?.email,
      emailVerified: user?.emailVerified,
    );
    debugPrint('Firestore Error: ${info.toJsonString()}');
    return info;
  }

  static Map<String, String> _authHeaders(String? idToken) {
    final h = <String, String>{'Content-Type': 'application/json'};
    if (idToken != null && idToken.trim().isNotEmpty) {
      h['Authorization'] = 'Bearer ${idToken.trim()}';
    }
    return h;
  }

  // ---------- Schema Sanitizers (100% synced with firestore.rules) ----------

  static String toValidDocId(String raw, String prefix) {
    var cleaned = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (cleaned.length > 120) cleaned = cleaned.substring(0, 120);
    if (cleaned.length < 3) {
      cleaned = '${prefix}_${DateTime.now().millisecondsSinceEpoch}';
    }
    return cleaned;
  }

  static String clampString(String? raw, int maxLen, [String fallback = '']) {
    final s = (raw ?? '').trim();
    final effective = s.isEmpty ? fallback : s;
    if (effective.length <= maxLen) return effective;
    return effective.substring(0, maxLen);
  }

  static double clampDouble(num? raw, double minVal, double maxVal, double fallback) {
    final v = raw?.toDouble();
    if (v == null || v.isNaN || v.isInfinite) return fallback;
    return v.clamp(minVal, maxVal).toDouble();
  }

  static String normalizeDateKey(String? raw) {
    final s = (raw ?? '').trim();
    if (RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(s)) return s;
    final parsed = DateTime.tryParse(s);
    if (parsed != null) return dayKey(parsed);
    return dayKey(DateTime.now());
  }

  static String _isoFromMs(int ms) {
    final safeMs = ms > 0 ? ms : DateTime.now().millisecondsSinceEpoch;
    final iso = DateTime.fromMillisecondsSinceEpoch(safeMs, isUtc: true).toIso8601String();
    return clampString(iso, 40, DateTime.now().toUtc().toIso8601String());
  }

  static String _normalizeLeaveType(String raw) {
    final low = raw.trim().toLowerCase();
    if (low.contains('sick')) return 'Sick Leave';
    if (low.contains('earn') || low.contains('paid')) return 'Earned Leave';
    if (low.contains('comp')) return 'Comp Off';
    return 'Casual Leave';
  }

  static String _normalizeLeaveStatus(String raw) {
    final low = raw.trim().toLowerCase();
    if (low == 'approved') return 'Approved';
    if (low == 'rejected' || low == 'cancelled' || low == 'canceled') return 'Rejected';
    return 'Pending';
  }

  static String _normalizeTourCategory(String raw) {
    final low = raw.trim().toLowerCase();
    if (low.contains('cab') || low.contains('auto') || low.contains('train') || low.contains('bus')) {
      return 'Travel / Cab';
    }
    if (low.contains('hotel') || low.contains('stay') || low.contains('lodg')) {
      return 'Hotel / Lodging';
    }
    if (low.contains('food') || low.contains('meal') || low.contains('allow')) {
      return 'Food / Allowance';
    }
    if (low.contains('material') || low.contains('site') || low.contains('tool')) {
      return 'Site Material';
    }
    return 'Fuel / Bike';
  }

  static String _normalizeTourStatus(String raw) {
    final low = raw.trim().toLowerCase();
    if (low == 'approved') return 'Approved';
    if (low == 'reimbursed' || low == 'paid') return 'Reimbursed';
    return 'Submitted';
  }

  static String _normalizeLeadStage(String raw) {
    final low = raw.trim().toLowerCase();
    if (low.contains('survey')) return 'Site Survey';
    if (low.contains('document') || low.contains('proposal') || low.contains('quot')) return 'Documents';
    if (low.contains('negot')) return 'Negotiation';
    if (low == 'won') return 'Won';
    if (low == 'lost') return 'Lost';
    return 'New';
  }

  static String _normalizeLeadSource(String raw) {
    final low = raw.trim().toLowerCase();
    if (low.contains('refer')) return 'Referral';
    if (low.contains('portal') || low.contains('web') || low.contains('online')) return 'Portal Enquiry';
    if (low.contains('walk')) return 'Walk-in';
    if (low.contains('tele') || low.contains('call') || low.contains('phone')) return 'Tele-Call';
    return 'Field Visit';
  }

  static String _normalizeMaintenanceType(ServiceType t) {
    switch (t) {
      case ServiceType.cleaning:
        return 'cleaning';
      case ServiceType.inverter:
        return 'inverter_inspection';
      case ServiceType.electrical:
        return 'electrical_check';
      case ServiceType.general:
        return 'other';
    }
  }

  static String _normalizeSoiling(String raw) {
    final low = raw.trim().toLowerCase();
    if (low.contains('light')) return 'Light Dust';
    if (low.contains('heavy') || low.contains('bird') || low.contains('pollen')) {
      return 'Heavy Pollen/Bird Droppings';
    }
    return 'Moderate Dirt';
  }

  static String? _normalizeUscStateId(String raw) {
    final low = raw.trim().toLowerCase();
    if (low == 'telangana' || low == 'tg') return 'telangana';
    if (low == 'andhra_pradesh' || low == 'andhra' || low == 'ap') return 'andhra_pradesh';
    if (low == 'odisha' || low == 'odissa' || low == 'od') return 'odissa';
    if (low == 'chandigarh' || low == 'chd') return 'chandigarh';
    return null;
  }

  static String _stateLabel(String stateId) {
    switch (stateId) {
      case 'telangana':
        return 'Telangana';
      case 'andhra_pradesh':
        return 'Andhra Pradesh';
      case 'odissa':
        return 'Odisha';
      case 'chandigarh':
        return 'Chandigarh';
      default:
        return 'Telangana';
    }
  }

  // ---------- Payload Builders (strictly matched to firestore.rules) ----------

  static Map<String, dynamic> buildAttendanceCreateFields(Attendance a, String uid) {
    final docId = toValidDocId(a.id, 'att');
    final hrs = a.outMs != null
        ? clampDouble((a.outMs! - a.inMs) / 3600000.0, 0, 24, 0)
        : 0.0;
    final out = <String, dynamic>{
      'id': docId,
      'dateKey': normalizeDateKey(a.day),
      'checkInTime': clampString(clockText(a.inMs), 24, '09:00 AM'),
      'status': a.inOffice ? 'present' : 'on_field',
      'locationLabel': clampString(
        a.inOffice ? 'Office Geofence Verified' : 'Field Site Check-In',
        160,
        'Field Site',
      ),
      'workHours': double.parse(hrs.toStringAsFixed(2)),
      'checkInType': a.inOffice ? 'office' : 'field_face_verified',
      'hasLiveFacePhoto': a.photo.trim().isNotEmpty,
      'checkedInAtIso': _isoFromMs(a.inMs),
      'ownerId': uid,
    };
    if (a.outMs != null) {
      out['checkOutTime'] = clampString(clockText(a.outMs!), 24);
    }
    if (a.lat != 0 || a.lng != 0) {
      out['gpsLat'] = clampDouble(a.lat, -90, 90, 0);
      out['gpsLng'] = clampDouble(a.lng, -180, 180, 0);
    }
    if (a.distanceM >= 0) {
      out['distanceFromOfficeM'] = clampDouble(a.distanceM, 0, 5000000, 0).round();
    }
    return out;
  }

  static Map<String, dynamic> buildAttendanceUpdateFields(Attendance a) {
    final hrs = a.outMs != null
        ? clampDouble((a.outMs! - a.inMs) / 3600000.0, 0, 24, 0)
        : 0.0;
    final out = <String, dynamic>{
      'status': a.inOffice ? 'present' : 'on_field',
      'locationLabel': clampString(
        a.inOffice ? 'Office Geofence Verified' : 'Field Site Check-In',
        160,
        'Field Site',
      ),
      'workHours': double.parse(hrs.toStringAsFixed(2)),
    };
    if (a.outMs != null) {
      out['checkOutTime'] = clampString(clockText(a.outMs!), 24);
    }
    return out;
  }

  static Map<String, dynamic> buildLeaveCreateFields(LeaveReq l, String uid) {
    final docId = toValidDocId(l.id, 'lv');
    return {
      'id': docId,
      'leaveType': _normalizeLeaveType(l.type),
      'fromDate': normalizeDateKey(l.from),
      'toDate': normalizeDateKey(l.to),
      'days': clampDouble(l.days, 1, 365, 1).round(),
      'reason': clampString(l.reason, 300, 'Personal leave'),
      'status': _normalizeLeaveStatus(l.status),
      'appliedAtIso': _isoFromMs(l.createdMs),
      'ownerId': uid,
    };
  }

  static Map<String, dynamic> buildLeaveUpdateFields(LeaveReq l) => {
        'status': _normalizeLeaveStatus(l.status),
        'reason': clampString(l.reason, 300, 'Personal leave'),
        'fromDate': normalizeDateKey(l.from),
        'toDate': normalizeDateKey(l.to),
        'days': clampDouble(l.days, 1, 365, 1).round(),
      };

  static Map<String, dynamic> buildTourBillCreateFields(TourBill t, String uid) {
    final docId = toValidDocId(t.id, 'tb');
    final out = <String, dynamic>{
      'id': docId,
      'tripTitle': clampString(t.site, 120, 'Site Visit'),
      'siteLocation': clampString(t.site, 120, 'Field Location'),
      'travelDate': normalizeDateKey(t.date),
      'category': _normalizeTourCategory(t.category),
      'distanceKm': double.parse(clampDouble(t.km, 0, 50000, 0).toStringAsFixed(1)),
      'amountInr': clampDouble(t.amount, 0, 10000000, 0).round(),
      'billRef': clampString('TB-$docId', 60, 'TB-REF'),
      'status': _normalizeTourStatus(t.status),
      'ownerId': uid,
    };
    if (t.notes.trim().isNotEmpty) {
      out['notes'] = clampString(t.notes, 300);
    }
    return out;
  }

  static Map<String, dynamic> buildTourBillUpdateFields(TourBill t) {
    final docId = toValidDocId(t.id, 'tb');
    final out = <String, dynamic>{
      'status': _normalizeTourStatus(t.status),
      'amountInr': clampDouble(t.amount, 0, 10000000, 0).round(),
      'distanceKm': double.parse(clampDouble(t.km, 0, 50000, 0).toStringAsFixed(1)),
      'billRef': clampString('TB-$docId', 60, 'TB-REF'),
    };
    if (t.notes.trim().isNotEmpty) {
      out['notes'] = clampString(t.notes, 300);
    }
    return out;
  }

  static Map<String, dynamic> buildLeadCreateFields(Lead l, String uid) {
    final docId = toValidDocId(l.id, 'lead');
    return {
      'id': docId,
      'customerName': clampString(l.name, 120, 'Solar Customer'),
      'mobileNumber': clampString(l.mobile, 20, '0000000000'),
      'city': clampString(l.address, 80, 'Hyderabad'),
      'propertyType': 'Residential',
      'monthlyBillInr': 0,
      'estimatedKwp': double.parse(clampDouble(l.kwp, 0, 50000, 0).toStringAsFixed(2)),
      'stage': _normalizeLeadStage(l.stage),
      'source': _normalizeLeadSource(l.source),
      'followUpDate': '',
      'notes': clampString(l.notes, 500),
      'createdAtIso': _isoFromMs(l.createdMs),
      'ownerId': uid,
    };
  }

  static Map<String, dynamic> buildLeadUpdateFields(Lead l) => {
        'stage': _normalizeLeadStage(l.stage),
        'notes': clampString(l.notes, 500),
        'estimatedKwp': double.parse(clampDouble(l.kwp, 0, 50000, 0).toStringAsFixed(2)),
        'city': clampString(l.address, 80, 'Hyderabad'),
        'propertyType': 'Residential',
      };

  static Map<String, dynamic> buildQuotationCreateFields(
    QuoteRec q,
    String uid, {
    String preparedByName = 'Solar Engineer',
    String preparedByDesignation = 'Solar Consultant',
    String preparedByMobile = '',
    String preparedByEmail = '',
  }) {
    final docId = toValidDocId(q.id, 'qt');
    final cap = clampDouble(q.kwp, 0.1, 50000, 3.0);
    final panelWp = clampDouble((q.data['panelWp'] as num?), 100, 2000, 550).round();
    final panelCount = math.max(1, ((cap * 1000) / panelWp).ceil()).clamp(1, 100000);
    final net = clampDouble(q.net, 0, 500000000, 0).round();
    final subsidy = clampDouble((q.data['subsidy'] as num?), 0, 50000000, 0).round();
    final discount = clampDouble((q.data['discount'] as num?), 0, 50000000, 0).round();
    final gross = clampDouble((q.data['gross'] as num?) ?? (net + subsidy + discount), 0, 500000000, net.toDouble()).round();
    final createdDate = q.createdMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(q.createdMs)
        : DateTime.now();
    final validUntil = dayKey(createdDate.add(const Duration(days: 15)));

    final out = <String, dynamic>{
      'id': docId,
      'quoteNumber': clampString(q.number, 40, 'QT-$docId'),
      'createdAtIso': _isoFromMs(q.createdMs),
      'validUntilDate': validUntil,
      'customerName': clampString(q.customer, 120, 'Valued Solar Customer'),
      'customerMobile': clampString(q.mobile, 24, 'Not Provided'),
      'customerEmail': clampString((q.data['customerEmail'] ?? '').toString(), 120),
      'siteAddress': clampString(q.place, 200, 'India'),
      'consumerCategory': 'Residential',
      'moduleStandard': 'DCR',
      'systemType': 'On-Grid',
      'capacityKwp': double.parse(cap.toStringAsFixed(2)),
      'panelBrand': clampString((q.data['panelBrand'] ?? '').toString(), 80, 'Tier-1 Mono PERC'),
      'panelWattageWp': panelWp,
      'panelCount': panelCount,
      'inverterBrand': clampString((q.data['inverterBrand'] ?? '').toString(), 80, 'Smart Grid-Tie Inverter'),
      'structureType': clampString((q.data['structure'] ?? '').toString(), 120, 'Elevated HDGI Structure'),
      'grossCostInr': gross,
      'subsidyInr': subsidy,
      'discountInr': discount,
      'gstPercent': double.parse(clampDouble((q.data['gstPct'] as num?), 0, 50, 8.9).toStringAsFixed(2)),
      'netPayableInr': net,
      'estimatedAnnualKwh': clampDouble(cap * 1450, 0, 100000000, 0).round(),
      'estimatedMonthlySavingsInr': clampDouble(cap * 120 * 7.5, 0, 50000000, 0).round(),
      'paybackYears': double.parse(clampDouble(net > 0 ? net / math.max(1.0, cap * 1450 * 7.5) : 0, 0, 50, 3.5).toStringAsFixed(1)),
      'notes': clampString((q.data['notes'] ?? '').toString(), 500),
      'preparedByName': clampString(preparedByName, 80, 'Solar Engineer'),
      'preparedByDesignation': clampString(preparedByDesignation, 80, 'Solar Consultant'),
      'preparedByMobile': clampString(preparedByMobile, 24),
      'preparedByEmail': clampString(preparedByEmail, 120),
      'ownerId': uid,
    };
    if (q.title.trim().isNotEmpty) {
      out['plantTitle'] = clampString(q.title, 140);
    }
    return out;
  }

  static Map<String, dynamic> buildQuotationUpdateFields(QuoteRec q) {
    final createdDate = q.createdMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(q.createdMs)
        : DateTime.now();
    final out = <String, dynamic>{
      'validUntilDate': dayKey(createdDate.add(const Duration(days: 15))),
      'notes': clampString((q.data['notes'] ?? '').toString(), 500),
      'discountInr': clampDouble((q.data['discount'] as num?), 0, 50000000, 0).round(),
      'netPayableInr': clampDouble(q.net, 0, 500000000, 0).round(),
    };
    if (q.title.trim().isNotEmpty) {
      out['plantTitle'] = clampString(q.title, 140);
    }
    return out;
  }

  static Map<String, dynamic> buildMaintenanceCreateFields(ServiceEntry m, String uid) {
    final docId = toValidDocId(m.id, 'mnt');
    final out = <String, dynamic>{
      'id': docId,
      'type': _normalizeMaintenanceType(m.type),
      'date': isoDate(m.date),
      'title': clampString(m.title, 140, 'Maintenance Service'),
      'soilingLevel': _normalizeSoiling(m.soiling),
      'efficiencyGainPercent': double.parse(clampDouble(m.yieldGain, 0, 100, 0).toStringAsFixed(1)),
      'notes': clampString(m.notes, 500),
      'cost': clampDouble(m.cost, 0, 10000000, 0).round(),
      'ownerId': uid,
    };
    if (m.technician.trim().isNotEmpty) {
      out['technicianName'] = clampString(m.technician, 80);
    }
    if (m.nextDue != null) {
      out['nextScheduledDate'] = isoDate(m.nextDue!);
    }
    if (m.plantId.trim().isNotEmpty) {
      out['plantId'] = clampString(m.plantId, 128);
    }
    return out;
  }

  static Map<String, dynamic> buildMaintenanceUpdateFields(ServiceEntry m) {
    final out = <String, dynamic>{
      'type': _normalizeMaintenanceType(m.type),
      'date': isoDate(m.date),
      'title': clampString(m.title, 140, 'Maintenance Service'),
      'soilingLevel': _normalizeSoiling(m.soiling),
      'efficiencyGainPercent': double.parse(clampDouble(m.yieldGain, 0, 100, 0).toStringAsFixed(1)),
      'notes': clampString(m.notes, 500),
      'cost': clampDouble(m.cost, 0, 10000000, 0).round(),
    };
    if (m.technician.trim().isNotEmpty) {
      out['technicianName'] = clampString(m.technician, 80);
    }
    if (m.nextDue != null) {
      out['nextScheduledDate'] = isoDate(m.nextDue!);
    }
    if (m.plantId.trim().isNotEmpty) {
      out['plantId'] = clampString(m.plantId, 128);
    }
    return out;
  }

  static Map<String, dynamic>? buildUscHistoryCreateFields(UscHistoryItem u, String uid) {
    final stateId = _normalizeUscStateId(u.stateId);
    if (stateId == null) return null;
    final cleanUsc = u.usc.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_\-/. ]'), '');
    if (cleanUsc.isEmpty) return null;
    final docId = toValidDocId('${stateId}_$cleanUsc', 'usc');
    final savedDt = u.savedAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(u.savedAt)
        : DateTime.now();
    final out = <String, dynamic>{
      'id': docId,
      'uscNumber': clampString(cleanUsc, 40, '00000000'),
      'discomShortName': clampString(u.discomName, 60, 'DISCOM'),
      'stateId': stateId,
      'stateName': _stateLabel(stateId),
      'avgMonthlyUnits': clampDouble(u.avgMonthlyUnits, 0, 1000000, 0).round(),
      'avgMonthlyBill': clampDouble(u.avgMonthlyUnits * 7.5, 0, 100000000, 0).round(),
      'monthsCount': 0,
      'verifiedMonthsCount': 0,
      'lastFetchedAtIst': clampString(dateText(savedDt), 60, 'Today'),
      'timestampIso': _isoFromMs(u.savedAt),
      'visibility': 'public',
      'ownerId': uid,
    };
    if (u.consumerName.trim().isNotEmpty) {
      out['consumerName'] = clampString(u.consumerName, 120);
    }
    return out;
  }

  // ---------- Core Firestore REST Transport (with server REQUEST_TIME) ----------

  /// Checks live Firestore connectivity against the configured named database.
  static Future<({bool ok, String message})> testConnection({String? idToken}) async {
    final uri = FirebaseAppConfig.documentUri('usc_history', extraQuery: {'pageSize': '1'});
    try {
      final resp = await http
          .get(uri, headers: _authHeaders(idToken))
          .timeout(const Duration(seconds: 7));
      if (resp.statusCode == 200 || resp.statusCode == 404) {
        return (
          ok: true,
          message: 'Firebase connected (${FirebaseAppConfig.projectId})',
        );
      }
      if (resp.statusCode == 403) {
        return (
          ok: true,
          message: 'Firebase reachable (${FirebaseAppConfig.projectId} · sign in for writes)',
        );
      }
      return (
        ok: false,
        message: 'Firebase HTTP ${resp.statusCode}',
      );
    } catch (e) {
      logFirestoreError(operationType: FirebaseOperationType.get, path: 'usc_history', error: e);
      return (
        ok: false,
        message: 'Firebase offline (local cache active)',
      );
    }
  }

  /// Upserts a document via Firestore `:commit` using server `REQUEST_TIME` transforms
  /// so `incoming().createdAt == request.time` and `incoming().updatedAt == request.time`
  /// in `firestore.rules` pass 100%.
  static Future<bool> commitUpsert({
    required String collection,
    required String docId,
    required Map<String, dynamic> createFields,
    required Map<String, dynamic> updateFields,
    required FirebaseAuthUser user,
  }) async {
    final path = '$collection/$docId';
    final headers = _authHeaders(user.idToken);

    try {
      final getResp = await http
          .get(FirebaseAppConfig.documentUri(path), headers: headers)
          .timeout(const Duration(seconds: 8));

      final exists = getResp.statusCode == 200;
      if (!exists && getResp.statusCode != 404) {
        logFirestoreError(
          operationType: FirebaseOperationType.get,
          path: path,
          error: 'HTTP ${getResp.statusCode}: ${getResp.body}',
          user: user,
        );
        return false;
      }

      final docName = FirebaseAppConfig.documentName(collection, docId);
      final Map<String, dynamic> writeOp;

      if (exists) {
        writeOp = {
          'update': {
            'name': docName,
            'fields': mapToFields(updateFields),
          },
          'updateMask': {
            'fieldPaths': updateFields.keys.toList(),
          },
          'updateTransforms': [
            {'fieldPath': 'updatedAt', 'setToServerValue': 'REQUEST_TIME'},
          ],
          'currentDocument': {'exists': true},
        };
      } else {
        writeOp = {
          'update': {
            'name': docName,
            'fields': mapToFields(createFields),
          },
          'updateTransforms': [
            {'fieldPath': 'createdAt', 'setToServerValue': 'REQUEST_TIME'},
            {'fieldPath': 'updatedAt', 'setToServerValue': 'REQUEST_TIME'},
          ],
          'currentDocument': {'exists': false},
        };
      }

      final commitResp = await http
          .post(
            FirebaseAppConfig.documentsCommitUri(),
            headers: headers,
            body: jsonEncode({'writes': [writeOp]}),
          )
          .timeout(const Duration(seconds: 10));

      if (commitResp.statusCode >= 200 && commitResp.statusCode < 300) {
        return true;
      }
      logFirestoreError(
        operationType: exists ? FirebaseOperationType.update : FirebaseOperationType.create,
        path: path,
        error: 'HTTP ${commitResp.statusCode}: ${commitResp.body}',
        user: user,
      );
      return false;
    } catch (e) {
      logFirestoreError(
        operationType: FirebaseOperationType.write,
        path: path,
        error: e,
        user: user,
      );
      return false;
    }
  }

  /// Executes a bounded owner-scoped query (`where ownerId == uid`, `limit: 100`)
  /// using Firestore REST `:runQuery`.
  static Future<List<Map<String, dynamic>>> queryByOwner({
    required String collection,
    required FirebaseAuthUser user,
    int limit = _kQueryLimit,
  }) async {
    try {
      final body = {
        'structuredQuery': {
          'from': [
            {'collectionId': collection},
          ],
          'where': {
            'fieldFilter': {
              'field': {'fieldPath': 'ownerId'},
              'op': 'EQUAL',
              'value': {'stringValue': user.uid},
            },
          },
          'limit': limit,
        },
      };

      final resp = await http
          .post(
            FirebaseAppConfig.runQueryUri(),
            headers: _authHeaders(user.idToken),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));

      if (resp.statusCode != 200) {
        logFirestoreError(
          operationType: FirebaseOperationType.list,
          path: collection,
          error: 'HTTP ${resp.statusCode}: ${resp.body}',
          user: user,
        );
        return const [];
      }

      final decoded = jsonDecode(resp.body);
      if (decoded is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final row in decoded) {
        if (row is Map && row['document'] is Map) {
          final doc = (row['document'] as Map).cast<String, dynamic>();
          if (doc['fields'] is Map) {
            out.add(fieldsToMap((doc['fields'] as Map).cast<String, dynamic>()));
          }
        }
      }
      return out;
    } catch (e) {
      logFirestoreError(
        operationType: FirebaseOperationType.list,
        path: collection,
        error: e,
        user: user,
      );
      return const [];
    }
  }

  /// Alias kept for backward compatibility with LoginPage ticket verification.
  static Future<Account?> verifyHashedLoginTicket({
    required UserRole role,
    required String mobile,
    required String pin,
  }) =>
      verifyTicketLogin(role: role, mobile: mobile, pin: pin);

  /// Verifies an Employee or Customer login ticket directly against Firestore's
  /// `auth_login_tickets/{sha256Hash}` collection (same format as SOLAR PLANNER).
  static Future<Account?> verifyTicketLogin({
    required UserRole role,
    required String mobile,
    required String pin,
  }) async {
    if (role == UserRole.admin) return null;
    final cleanMobile = normalizeMobile(mobile);
    final cleanPin = onlyDigits(pin);
    if (cleanMobile.length != 10 || cleanPin.length < 4) return null;

    final ticketHash = buildTicketHash(role: role, mobile: cleanMobile, pin: cleanPin);
    final uri = FirebaseAppConfig.documentUri('auth_login_tickets/$ticketHash');

    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(resp.body);
      if (body is! Map || body['fields'] is! Map) return null;
      final map = fieldsToMap((body['fields'] as Map).cast<String, dynamic>());
      final isActive = map['isActive'] != false;
      if (!isActive) return null;

      final roleStr = (map['role'] ?? role.name).toString().toLowerCase().trim();
      final resolvedRole = roleStr == 'employee' ? UserRole.employee : UserRole.customer;
      if (resolvedRole != role) return null;

      return Account(
        id: (map['recordId'] ?? '${resolvedRole.name}_$cleanMobile').toString(),
        role: resolvedRole,
        mobile: cleanMobile,
        otp: cleanPin,
        active: true,
        name: (map['displayName'] ?? map['fullName'] ?? '').toString(),
        designation: (map['designation'] ?? '').toString(),
        email: (map['email'] ?? '').toString(),
        employeeId: (map['employeeId'] ?? '').toString(),
        department: (map['department'] ?? '').toString(),
        branch: (map['branch'] ?? '').toString(),
        usc: (map['uscNumber'] ?? '').toString(),
        address: (map['address'] ?? '').toString(),
        assignedPlantName: (map['plantName'] ?? '').toString(),
        assignedInverterBrand: (map['inverterBrand'] ?? '').toString(),
        assignedInverterSerial: (map['inverterSerial'] ?? '').toString(),
        assignedCapacityKw: (map['assignedCapacityKw'] as num?)?.toDouble(),
      );
    } catch (e) {
      logFirestoreError(
        operationType: FirebaseOperationType.get,
        path: 'auth_login_tickets/$ticketHash',
        error: e,
      );
      return null;
    }
  }

  /// Fetches shared USC history documents from Firebase Firestore.
  static Future<List<Map<String, dynamic>>> fetchSharedUscHistory({
    int pageSize = 25,
    String? idToken,
  }) async {
    final uri = FirebaseAppConfig.documentUri(
      'usc_history',
      extraQuery: {'pageSize': '$pageSize'},
    );
    try {
      final resp = await http
          .get(uri, headers: _authHeaders(idToken))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return const [];
      final body = jsonDecode(resp.body);
      if (body is! Map || body['documents'] is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final doc in body['documents'] as List) {
        if (doc is Map && doc['fields'] is Map) {
          out.add(fieldsToMap((doc['fields'] as Map).cast<String, dynamic>()));
        }
      }
      return out;
    } catch (e) {
      logFirestoreError(operationType: FirebaseOperationType.list, path: 'usc_history', error: e);
      return const [];
    }
  }

  /// Full bidirectional Firestore sync (push local changes + merge remote cloud records)
  /// across Attendance, Leaves, Tour Bills, Leads, Quotations, Maintenance, and USC History.
  static Future<FirebaseCloudSyncResult> syncAllOperations({
    required FirebaseAuthUser user,
    required EmpData emp,
    required List<ServiceEntry> services,
    required List<UscHistoryItem> uscHistory,
    required String actorName,
    required String actorDesignation,
    required String actorMobile,
    required String actorEmail,
    void Function(ServiceEntry entry)? onRemoteService,
    void Function(UscHistoryItem item)? onRemoteUsc,
  }) async {
    if (!user.canWriteFirestore) {
      return const FirebaseCloudSyncResult(
        ok: false,
        pushedCount: 0,
        pulledCount: 0,
        failedCount: 0,
        summary: 'Verify Google / Firebase email to enable direct Firestore sync',
      );
    }

    var pushed = 0;
    var pulled = 0;
    var failed = 0;

    // 1. Push Attendance
    for (final a in emp.attendance.take(_kMaxPushPerCollection)) {
      final ok = await commitUpsert(
        collection: 'employee_attendance',
        docId: toValidDocId(a.id, 'att'),
        createFields: buildAttendanceCreateFields(a, user.uid),
        updateFields: buildAttendanceUpdateFields(a),
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 2. Push Leaves
    for (final l in emp.leaves.take(_kMaxPushPerCollection)) {
      final ok = await commitUpsert(
        collection: 'employee_leaves',
        docId: toValidDocId(l.id, 'lv'),
        createFields: buildLeaveCreateFields(l, user.uid),
        updateFields: buildLeaveUpdateFields(l),
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 3. Push Tour Bills
    for (final t in emp.tours.take(_kMaxPushPerCollection)) {
      final ok = await commitUpsert(
        collection: 'employee_tour_bills',
        docId: toValidDocId(t.id, 'tb'),
        createFields: buildTourBillCreateFields(t, user.uid),
        updateFields: buildTourBillUpdateFields(t),
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 4. Push Leads
    for (final l in emp.leads.take(_kMaxPushPerCollection)) {
      final ok = await commitUpsert(
        collection: 'solar_leads',
        docId: toValidDocId(l.id, 'lead'),
        createFields: buildLeadCreateFields(l, user.uid),
        updateFields: buildLeadUpdateFields(l),
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 5. Push Quotations
    for (final q in emp.quotes.take(_kMaxPushPerCollection)) {
      final ok = await commitUpsert(
        collection: 'solar_quotations',
        docId: toValidDocId(q.id, 'qt'),
        createFields: buildQuotationCreateFields(
          q,
          user.uid,
          preparedByName: actorName,
          preparedByDesignation: actorDesignation,
          preparedByMobile: actorMobile,
          preparedByEmail: actorEmail.isNotEmpty ? actorEmail : user.email,
        ),
        updateFields: buildQuotationUpdateFields(q),
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 6. Push Maintenance / Service Records
    for (final m in services.take(_kMaxPushPerCollection)) {
      final ok = await commitUpsert(
        collection: 'maintenance_records',
        docId: toValidDocId(m.id, 'mnt'),
        createFields: buildMaintenanceCreateFields(m, user.uid),
        updateFields: buildMaintenanceUpdateFields(m),
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 7. Push Shared USC History
    for (final u in uscHistory.take(20)) {
      final createFields = buildUscHistoryCreateFields(u, user.uid);
      if (createFields == null) continue;
      final docId = createFields['id'].toString();
      final updateFields = <String, dynamic>{
        if (createFields.containsKey('consumerName')) 'consumerName': createFields['consumerName'],
        'avgMonthlyUnits': createFields['avgMonthlyUnits'],
        'avgMonthlyBill': createFields['avgMonthlyBill'],
        'monthsCount': createFields['monthsCount'],
        'verifiedMonthsCount': createFields['verifiedMonthsCount'],
        'lastFetchedAtIst': createFields['lastFetchedAtIst'],
        'timestampIso': createFields['timestampIso'],
      };
      final ok = await commitUpsert(
        collection: 'usc_history',
        docId: docId,
        createFields: createFields,
        updateFields: updateFields,
        user: user,
      );
      if (ok) {
        pushed++;
      } else {
        failed++;
      }
    }

    // 8. Pull remote records from Firestore and merge missing items locally
    final existingLeaveIds = emp.leaves.map((e) => toValidDocId(e.id, 'lv')).toSet();
    final remoteLeaves = await queryByOwner(collection: 'employee_leaves', user: user);
    for (final r in remoteLeaves) {
      final id = (r['id'] ?? '').toString();
      if (id.isEmpty || existingLeaveIds.contains(id)) continue;
      emp.addLeave(LeaveReq(
        id: id,
        type: (r['leaveType'] ?? 'Casual Leave').toString(),
        from: (r['fromDate'] ?? '').toString(),
        to: (r['toDate'] ?? '').toString(),
        reason: (r['reason'] ?? '').toString(),
        status: (r['status'] ?? 'Pending').toString(),
        createdMs: DateTime.tryParse((r['appliedAtIso'] ?? '').toString())?.millisecondsSinceEpoch ??
            DateTime.now().millisecondsSinceEpoch,
      ));
      existingLeaveIds.add(id);
      pulled++;
    }

    final existingTourIds = emp.tours.map((e) => toValidDocId(e.id, 'tb')).toSet();
    final remoteTours = await queryByOwner(collection: 'employee_tour_bills', user: user);
    for (final r in remoteTours) {
      final id = (r['id'] ?? '').toString();
      if (id.isEmpty || existingTourIds.contains(id)) continue;
      emp.addTour(TourBill(
        id: id,
        date: (r['travelDate'] ?? '').toString(),
        site: (r['siteLocation'] ?? r['tripTitle'] ?? '').toString(),
        category: (r['category'] ?? 'Fuel / Bike').toString(),
        km: (r['distanceKm'] as num?)?.toDouble() ?? 0,
        amount: (r['amountInr'] as num?)?.toDouble() ?? 0,
        notes: (r['notes'] ?? '').toString(),
        status: (r['status'] ?? 'Submitted').toString(),
      ));
      existingTourIds.add(id);
      pulled++;
    }

    final existingLeadIds = emp.leads.map((e) => toValidDocId(e.id, 'lead')).toSet();
    final remoteLeads = await queryByOwner(collection: 'solar_leads', user: user);
    for (final r in remoteLeads) {
      final id = (r['id'] ?? '').toString();
      if (id.isEmpty || existingLeadIds.contains(id)) continue;
      final createdMs = DateTime.tryParse((r['createdAtIso'] ?? '').toString())?.millisecondsSinceEpoch ??
          DateTime.now().millisecondsSinceEpoch;
      emp.upsertLead(Lead(
        id: id,
        name: (r['customerName'] ?? '').toString(),
        mobile: (r['mobileNumber'] ?? '').toString(),
        address: (r['city'] ?? '').toString(),
        source: (r['source'] ?? 'Field Visit').toString(),
        stage: (r['stage'] ?? 'New').toString(),
        notes: (r['notes'] ?? '').toString(),
        kwp: (r['estimatedKwp'] as num?)?.toDouble() ?? 0,
        createdMs: createdMs,
      ));
      existingLeadIds.add(id);
      pulled++;
    }

    final existingQuoteIds = emp.quotes.map((e) => toValidDocId(e.id, 'qt')).toSet();
    final remoteQuotes = await queryByOwner(collection: 'solar_quotations', user: user);
    for (final r in remoteQuotes) {
      final id = (r['id'] ?? '').toString();
      if (id.isEmpty || existingQuoteIds.contains(id)) continue;
      final createdMs = DateTime.tryParse((r['createdAtIso'] ?? '').toString())?.millisecondsSinceEpoch ??
          DateTime.now().millisecondsSinceEpoch;
      emp.addQuote(QuoteRec(
        id: id,
        number: (r['quoteNumber'] ?? id).toString(),
        title: (r['plantTitle'] ?? '${r['capacityKwp'] ?? 3} kW Solar Proposal').toString(),
        customer: (r['customerName'] ?? '').toString(),
        mobile: (r['customerMobile'] ?? '').toString(),
        place: (r['siteAddress'] ?? '').toString(),
        kwp: (r['capacityKwp'] as num?)?.toDouble() ?? 3,
        net: (r['netPayableInr'] as num?)?.toDouble() ?? 0,
        createdMs: createdMs,
        data: r,
      ));
      existingQuoteIds.add(id);
      pulled++;
    }

    if (onRemoteService != null) {
      final existingServiceIds = services.map((e) => toValidDocId(e.id, 'mnt')).toSet();
      final remoteMaint = await queryByOwner(collection: 'maintenance_records', user: user);
      for (final r in remoteMaint) {
        final id = (r['id'] ?? '').toString();
        if (id.isEmpty || existingServiceIds.contains(id)) continue;
        final typeStr = (r['type'] ?? 'other').toString();
        final stype = typeStr == 'cleaning'
            ? ServiceType.cleaning
            : typeStr == 'inverter_inspection'
                ? ServiceType.inverter
                : typeStr == 'electrical_check'
                    ? ServiceType.electrical
                    : ServiceType.general;
        onRemoteService(ServiceEntry(
          id: id,
          type: stype,
          date: DateTime.tryParse((r['date'] ?? '').toString()) ?? DateTime.now(),
          title: (r['title'] ?? '').toString(),
          technician: (r['technicianName'] ?? '').toString(),
          notes: (r['notes'] ?? '').toString(),
          soiling: (r['soilingLevel'] ?? 'moderate').toString(),
          nextDue: r['nextScheduledDate'] is String ? DateTime.tryParse(r['nextScheduledDate'] as String) : null,
          yieldGain: (r['efficiencyGainPercent'] as num?)?.toDouble() ?? 0,
          cost: (r['cost'] as num?)?.toDouble() ?? 0,
          plantId: (r['plantId'] ?? '').toString(),
        ));
        existingServiceIds.add(id);
        pulled++;
      }
    }

    if (onRemoteUsc != null) {
      final existingUscs = uscHistory.map((e) => e.usc.trim().toUpperCase()).toSet();
      final remoteUscs = await fetchSharedUscHistory(pageSize: 20, idToken: user.idToken);
      for (final r in remoteUscs) {
        final usc = (r['uscNumber'] ?? '').toString().trim();
        if (usc.isEmpty || existingUscs.contains(usc.toUpperCase())) continue;
        final rawState = (r['stateId'] ?? 'telangana').toString();
        onRemoteUsc(UscHistoryItem(
          usc: usc,
          stateId: rawState == 'odissa' ? 'odisha' : rawState,
          discomName: (r['discomShortName'] ?? '').toString(),
          consumerName: (r['consumerName'] ?? '').toString(),
          avgMonthlyUnits: (r['avgMonthlyUnits'] as num?)?.toDouble() ?? 0,
          savedAt: DateTime.tryParse((r['timestampIso'] ?? '').toString())?.millisecondsSinceEpoch ??
              DateTime.now().millisecondsSinceEpoch,
        ));
        existingUscs.add(usc.toUpperCase());
        pulled++;
      }
    }

    final ok = failed == 0 || pushed > 0 || pulled > 0;
    final summary = 'Firestore synced ($pushed up, $pulled down${failed > 0 ? ', $failed skipped' : ''})';
    return FirebaseCloudSyncResult(
      ok: ok,
      pushedCount: pushed,
      pulledCount: pulled,
      failedCount: failed,
      summary: summary,
    );
  }
}
