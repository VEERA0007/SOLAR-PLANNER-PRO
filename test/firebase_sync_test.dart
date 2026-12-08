import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:solar_plant/core/accounts.dart';
import 'package:solar_plant/core/backend_service.dart';
import 'package:solar_plant/core/emp_data.dart';
import 'package:solar_plant/core/firebase_config.dart';
import 'package:solar_plant/core/firebase_service.dart';
import 'package:solar_plant/core/service_data.dart';

void main() {
  test('Firebase config targets named Enterprise Firestore database for SOLAR PLANNER PRO', () {
    expect(FirebaseAppConfig.appName, 'SOLAR PLANNER PRO');
    expect(FirebaseAppConfig.projectId, 'gen-lang-client-0081644580');
    expect(
      FirebaseAppConfig.firestoreDatabaseId,
      'ai-studio-solarplant-474531b1-5b82-4e28-ba32-abbcb4263731',
    );
    expect(
      FirebaseAppConfig.documentsCommitUri().toString(),
      contains('/databases/ai-studio-solarplant-474531b1-5b82-4e28-ba32-abbcb4263731/documents:commit'),
    );
    expect(
      FirebaseAppConfig.runQueryUri().toString(),
      contains('/databases/ai-studio-solarplant-474531b1-5b82-4e28-ba32-abbcb4263731/documents:runQuery'),
    );
  });

  test('Pure-Dart SHA-256 matches FIPS-180-4 test vector and ticket hash format', () {
    expect(
      FirebaseService.sha256Hex('abc'),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    final hash = FirebaseService.buildTicketHash(
      role: UserRole.employee,
      mobile: '+91 95333 34645',
      pin: '012027',
    );
    expect(hash.length, 64);
    expect(RegExp(r'^[a-f0-9]{64}$').hasMatch(hash), isTrue);
  });

  test('Firestore REST value encoding and decoding round-trip cleanly', () {
    final original = <String, dynamic>{
      'id': 'att_101',
      'workHours': 8.5,
      'days': 3,
      'hasLiveFacePhoto': true,
      'tags': ['solar', 'pro'],
      'meta': {'branch': 'Hyderabad'},
    };
    final encoded = FirebaseService.mapToFields(original);
    final decoded = FirebaseService.fieldsToMap(encoded);
    expect(decoded['id'], 'att_101');
    expect(decoded['workHours'], 8.5);
    expect(decoded['days'], 3);
    expect(decoded['hasLiveFacePhoto'], isTrue);
    expect(decoded['tags'], ['solar', 'pro']);
    expect((decoded['meta'] as Map)['branch'], 'Hyderabad');
  });

  test('Attendance payload strictly obeys firestore.rules (no raw photo, valid enums, clamped hours)', () {
    final att = Attendance(
      id: 'att-001',
      day: '2026-12-08',
      inMs: DateTime(2026, 12, 8, 9, 0).millisecondsSinceEpoch,
      outMs: DateTime(2026, 12, 8, 18, 30).millisecondsSinceEpoch,
      inOffice: false,
      distanceM: 420.5,
      lat: 17.385,
      lng: 78.4867,
      photo: 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
    );
    final fields = FirebaseService.buildAttendanceCreateFields(att, 'uid_12345');
    expect(fields['ownerId'], 'uid_12345');
    expect(fields['status'], 'on_field');
    expect(fields['checkInType'], 'field_face_verified');
    expect(fields['hasLiveFacePhoto'], isTrue);
    expect(fields.containsKey('photo'), isFalse);
    expect(fields['workHours'], 9.5);
    expect(fields['dateKey'], '2026-12-08');
  });

  test('Leaves, Tour Bills, Leads, Quotations, Maintenance, and USC payloads match firestore.rules enums', () {
    const uid = 'uid_emp_01';

    final lv = FirebaseService.buildLeaveCreateFields(
      LeaveReq(
        id: 'lv1',
        type: 'Sick leave',
        from: '2026-12-10',
        to: '2026-12-12',
        reason: 'Fever',
        status: 'Cancelled',
        createdMs: 1765200000000,
      ),
      uid,
    );
    expect(lv['leaveType'], 'Sick Leave');
    expect(lv['status'], 'Rejected');
    expect(lv['days'], 3);

    final tb = FirebaseService.buildTourBillCreateFields(
      TourBill(
        id: 'tb1',
        date: '2026-12-08',
        site: 'Warangal 50kW Site',
        category: 'Travel / fuel',
        km: 142.6,
        amount: 950,
      ),
      uid,
    );
    expect(tb['category'], 'Fuel / Bike');
    expect(tb['status'], 'Submitted');
    expect(tb['amountInr'], 950);

    final ld = FirebaseService.buildLeadCreateFields(
      Lead(
        id: 'ld1',
        name: 'Ramesh Rao',
        mobile: '9876543210',
        address: 'Karimnagar',
        source: 'Walk-in',
        stage: 'Quotation sent',
        kwp: 5.5,
        createdMs: 1765200000000,
      ),
      uid,
    );
    expect(ld['stage'], 'Proposal Sent');
    expect(ld['source'], 'Walk-in');
    expect(ld['propertyType'], 'Residential');

    final qt = FirebaseService.buildQuotationCreateFields(
      QuoteRec(
        id: 'qt1',
        number: 'GS-202612-001',
        title: '5 kW Rooftop Solar',
        customer: 'Suresh',
        mobile: '9988776655',
        place: 'Hyderabad',
        kwp: 5,
        net: 245000,
        createdMs: 1765200000000,
        data: const {'subsidy': 78000},
      ),
      uid,
    );
    expect(qt['consumerCategory'], 'Residential');
    expect(qt['moduleStandard'], 'DCR');
    expect(qt['systemType'], 'On-Grid');
    expect(qt['panelCount'], greaterThan(0));

    final mnt = FirebaseService.buildMaintenanceCreateFields(
      ServiceEntry(
        id: 'mnt1',
        type: ServiceType.inverter,
        date: DateTime(2026, 12, 8),
        title: 'Inverter fan cleaning',
        soiling: 'heavy',
        yieldGain: 6.4,
        cost: 1200,
      ),
      uid,
    );
    expect(mnt['type'], 'inverter_inspection');
    expect(mnt['soilingLevel'], 'Heavy Pollen/Bird Droppings');

    final usc = FirebaseService.buildUscHistoryCreateFields(
      const UscHistoryItem(
        usc: '1122334455',
        stateId: 'odisha',
        discomName: 'TPCODL',
        consumerName: 'Anil',
        avgMonthlyUnits: 420,
        savedAt: 1765200000000,
      ),
      uid,
    );
    expect(usc, isNotNull);
    expect(usc!['stateId'], 'odissa');
    expect(usc['visibility'], 'public');
  });

  test('FirestoreErrorInfo serializes structured JSON error diagnostics', () {
    const info = FirestoreErrorInfo(
      error: 'PERMISSION_DENIED',
      operationType: FirebaseOperationType.write,
      path: 'employee_attendance/att_1',
      userId: 'uid_abc',
      email: 'emp@example.com',
      emailVerified: true,
    );
    final decoded = jsonDecode(info.toJsonString()) as Map<String, dynamic>;
    expect(decoded['operationType'], 'write');
    expect(decoded['path'], 'employee_attendance/att_1');
    expect((decoded['authInfo'] as Map)['emailVerified'], isTrue);
  });
}
