import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solar_plant/core/attendance_logic.dart';
import 'package:solar_plant/core/calc.dart';
import 'package:solar_plant/core/quotation.dart';
import 'package:solar_plant/export/quotation_share.dart';

Quotation _quote({String name = 'Ravi Kumar', String mobile = '9876543210', String place = 'Kukatpally, Hyderabad', String title = ''}) {
  final e = EstimateInput(mode: 'bill', monthlyBill: 4000, tariff: 7.5, yieldPerKwDay: 4.3, dcr: true, subsidy: true);
  final first = calculate(e);
  e.costPerKw = defaultRatePerKw(first.kw, 'DCR', 'On-Grid') * 1.089;
  final r = calculate(e);
  final input = quotationFromEstimate(
    e: e,
    r: r,
    quoteNumber: 'GS-TEST-001',
    customerName: name,
    customerMobile: mobile,
    sitePlace: place,
    plantTitle: title,
    preparedBy: 'Solar Manager',
    preparedByMobile: '9533334645',
  );
  return Quotation.build(input);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('one quotation engine', () {
    final e = EstimateInput(mode: 'bill', monthlyBill: 4000, tariff: 7.5, yieldPerKwDay: 4.3, dcr: true, subsidy: true);
    final first = calculate(e);
    e.costPerKw = defaultRatePerKw(first.kw, 'DCR', 'On-Grid') * 1.089;
    final r = calculate(e);
    final q = _quote();

    test('capacity, panels and generation equal the Estimator numbers', () {
      expect(q.capacityKwp, closeTo(r.kw, 0.01));
      expect(q.est.panels, r.panels);
      expect(q.annualGen, closeTo(r.gen1, 1));
    });
    test('gross cost is the Estimator cost, net payable is gross minus subsidy', () {
      expect(q.grossCost, closeTo(r.cost, r.cost * 0.005));
      expect(q.netPayable, closeTo((q.grossCost - q.subsidy).clamp(0, double.infinity), 1));
    });
    test('12 months, 25 years, payment stages add up to 100 %', () {
      expect(q.monthly.length, 12);
      expect(q.yearly.length, 25);
      expect(q.stages.fold<int>(0, (a, s) => a + s.pct), 100);
      // the customer pays the gross amount in stages; the central subsidy is credited to the customer later
      expect(q.stages.fold<double>(0, (a, s) => a + s.amount), closeTo(q.grossCost, 5));
    });
    test('bill of materials is filled and numbered', () {
      expect(q.bom.length, greaterThanOrEqualTo(10));
      for (var i = 0; i < q.bom.length; i++) {
        expect(q.bom[i].slNo, i + 1);
        expect(q.bom[i].component, isNotEmpty);
      }
    });
    test('heading line carries the plant title, place and mobile', () {
      expect(q.headline, contains('Kukatpally, Hyderabad'));
      expect(q.headline, contains('9876543210'));
      expect(q.headline, contains('kW'));
      final custom = _quote(title: '5 kWp Rooftop Plant for Ravi');
      expect(custom.headline.startsWith('5 kWp Rooftop Plant for Ravi'), true);
    });
    test('file name uses quote number, customer and size', () {
      expect(q.fileBase, startsWith('GS-TEST-001_Ravi_Kumar_'));
      expect(q.fileBase, endsWith('kW'));
    });
  });

  group('files', () {
    test('the PDF is a real PDF, longer than a page, and the Word file is a valid docx', () async {
      final q = _quote();
      final pdf = await quotationPdfBytes(q);
      expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
      expect(pdf.length, greaterThan(20000));
      final docx = await quotationDocxBytes(q);
      final zip = ZipDecoder().decodeBytes(docx);
      final names = zip.files.map((f) => f.name).toSet();
      expect(names, containsAll(['[Content_Types].xml', 'word/document.xml']));
      final doc = String.fromCharCodes(zip.files.firstWhere((f) => f.name == 'word/document.xml').content as List<int>);
      // the same numbers as the quotation object
      expect(doc, contains('Ravi Kumar'));
      expect(doc, contains('Kukatpally, Hyderabad'));
      // year-wise chart sits below the month-wise chart
      expect(doc, contains('Year 25'));
      expect(doc.indexOf('Year 1'), greaterThan(doc.indexOf('Dec')));

      // keep samples so the CI job can render them and attach the pictures
      final dir = Directory('quote_samples')..createSync(recursive: true);
      File('${dir.path}/quotation.pdf').writeAsBytesSync(pdf);
      File('${dir.path}/quotation.docx').writeAsBytesSync(Uint8List.fromList(docx));
    });

    test('a quotation without customer details still builds', () async {
      final q = _quote(name: '', mobile: '', place: '');
      expect((await quotationPdfBytes(q)).length, greaterThan(10000));
      expect((await quotationDocxBytes(q)).length, greaterThan(5000));
    });
  });

  group('attendance location rules', () {
    const lat = 17.4375, lng = 78.4483;
    test('inside 50 m of the office is an office check-in', () {
      final c = classifyCheckIn(lat: lat + 0.0002, lng: lng, officeLat: lat, officeLng: lng); // about 22 m
      expect(c.kind, CheckKind.office);
      expect(c.distanceM, lessThan(50));
    });
    test('beyond 50 m needs the camera (field check-in)', () {
      final c = classifyCheckIn(lat: lat + 0.0006, lng: lng, officeLat: lat, officeLng: lng); // about 67 m
      expect(c.kind, CheckKind.field);
      expect(c.distanceM, greaterThan(50));
    });
    test('no office position set: never counted as in office', () {
      expect(classifyCheckIn(lat: lat, lng: lng).kind, CheckKind.field);
    });
    test('haversine matches a known distance', () {
      // one degree of latitude is about 111.2 km
      expect(haversineM(17, 78, 18, 78), closeTo(111195, 300));
    });
  });
}
