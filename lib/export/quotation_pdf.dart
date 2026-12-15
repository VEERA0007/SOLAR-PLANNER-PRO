import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../core/calc.dart';
import '../core/quotation.dart';
import 'text_clean.dart';

const String kCompanyName = 'Genesis Poweronics India Private Limited (Gensolar)';

const _green = PdfColor.fromInt(0xFF0E6B4E);
const _gold = PdfColor.fromInt(0xFFFACC15);
const _ink = PdfColor.fromInt(0xFF0F172A);
const _slate = PdfColor.fromInt(0xFF1E293B);
const _muted = PdfColor.fromInt(0xFF475569);
const _grayLabel = PdfColor.fromInt(0xFF64748B);
const _border = PdfColor.fromInt(0xFFCBD5E1);
const _borderDark = PdfColor.fromInt(0xFF94A3B8);
const _cellShade = PdfColor.fromInt(0xFFF4F7F9);
const _zebra = PdfColor.fromInt(0xFFF8FAFC);
const _bankFill = PdfColor.fromInt(0xFFF0FDF4);
const _coverBgMask = PdfColor.fromInt(0xFFF2F2F2);
const _stampInk = PdfColor.fromInt(0xFF1E3A8A);
const _sigInk = PdfColor.fromInt(0xFF0F2D6B);
const _barGrey = PdfColor.fromInt(0xFF94A3B8);
const _barGreen = PdfColor.fromInt(0xFF16A34A);
const _barBlue = PdfColor.fromInt(0xFF2563EB);
const _barAmber = PdfColor.fromInt(0xFFF59E0B);

const List<String> _kPage3TermsBullets = [
  'Taxes: GST will be charged as per applicable norms - 5% on 70% of the project value (inverter & panels) and 18% on 30% of the project value (other components/services), resulting in an effective rate of ~8.9%. Any statutory revisions or new taxes/duties at the time of dispatch will be extra.',
  "In the event of order cancellation 10% of order value shall be forfeited. No CASH transaction is allowed. If paid in CASH, the company shall not hold the responsibility for the non-credit of the amount in the company's account.",
  'Note: Purchase Order to be released on our Works Address: M/s. Genesis Poweronics India Pvt. Ltd., Plot No.21 & 22, Phase -IV, IDA, Jeedimetla, Hyderabad.',
];

const String _kPage3BankLine =
    'Bank Details: A/C Name: GENESIS POWERONICS INDIA PRIVATE LIMITED, Bank: SBI BANK A/c No: 35164436676, IFSC Code: SBIN0013270. Branch: CITY CENTER, BANJARAHILLS, HYDERABAD. GSTIN: 36AACCG6182G1ZK';

const List<String> _kScopeGenSolar = [
  'Detailed site survey, rooftop shadow assessment, load evaluation and south-facing solar PV engineering layout.',
  'Supply of Tier-1 solar PV modules, inverter, mounting structure and Balance of System (Annexures A to C & BOM) with serial warranty certificates.',
  'Safe packing, transit insurance, material delivery to site and rooftop hoisting/handling of all supplied solar equipment.',
  'Design, fabrication and installation of hot-dip galvanized (HDGI) module mounting structure with chemical anchor grouting & epoxy waterproofing at leg bases.',
  'Complete DC & AC electrical BOS installation including UV-resistant solar cables, conduits, ACDB, DCDB, SPDs, MCBs and safety isolators.',
  'Installation of 3 dedicated chemical copper-bonded earthing pits (AC, DC & Lightning) with pit covers and ESE / multi-spike lightning arrestor.',
  'End-to-end DISCOM technical feasibility, CEIG inspection (if applicable) and bi-directional net-metering liaison and approvals.',
  'Pre-commissioning electrical safety checks (insulation resistance, open-circuit voltage, earthing continuity) and utility grid synchronization.',
  'PM Surya Ghar Muft Bijli Yojana National Portal registration, installation upload and DBT subsidy claim filing (for eligible residential DCR systems).',
  'Wi-Fi cloud monitoring app onboarding, single-line diagram (SLD), warranty dossiers and as-built handover documentation.',
  'Post-commissioning owner orientation, 2-year workmanship warranty and responsive after-sales O&M support.',
];

const List<String> _kScopeClient = [
  'Providing clear, obstruction-free rooftop access, stairway/ladder entry and safe lockable material storage during execution.',
  'Providing construction water and single / three-phase power supply on site during fabrication, installation and testing.',
  'Ensuring rooftop structural soundness and completing any pre-existing civil repairs or waterproofing prior to MMS installation.',
  'Furnishing timely KYC, latest electricity bill (USC / service no.), ownership proof and DBT bank mandate for DISCOM & PM Surya Ghar portal.',
  'Paying statutory DISCOM application, bi-directional meter cost or sanctioned load enhancement fees (where billed directly by DISCOM).',
  'Providing continuous home Wi-Fi / internet connectivity near the inverter location for real-time cloud generation monitoring.',
  'Ensuring periodic cleaning of solar PV modules and maintaining a shadow-free rooftop for optimal energy generation.',
];

const List<String> _kPage6ModuleSubs = [
  '5 years for material & workmanship (12 years manufacturer product warranty on Tier-1 DCR/Non-DCR modules).',
  '10 years limited warranty of 90% power output.',
  '25 years limited linear performance warranty of 80% power output.',
];

const List<String> _kPage6WarrantyBullets = [
  "Inverter: 8 years manufacturer's warranty (as per OEM terms).",
  'BOM Materials: 1 year standard warranty; Workmanship: 2 years installation warranty by Gen Solar.',
  'All warranties commence from the official date of system commissioning.',
];

const List<String> _kPage6ExclusionsBullets = [
  'Damage due to misuse, negligence, poor maintenance, abnormal service, or unauthorized third-party tampering.',
  'Electrical faults, surges, or tripping arising from unstable local grid supply or customer-side internal wiring.',
  'Exposure to abnormal environmental conditions (acid rain, cyclones, unprecedented heavy winds, floods, lightning strikes, etc.).',
];

const List<String> _kPage6ClientRespBullets = [
  'Provide unhindered site access, utility power/water and rooftop readiness before project commencement.',
  'Carry out non-standard civil works if required (trenching, deep foundations, fencing, roof drainage, parapet repairs, etc.).',
  'Provide continuous internet connectivity at the inverter location and ensure regular solar panel cleaning for optimum yield.',
  'Support with timely consumer signatures, permits, society NOCs, DISCOM approvals and statutory clearances.',
];

const List<String> _kPage7ClosingBullets = [
  'Project commissioning dates may vary as per state-wise DISCOM net-metering policy and inspection schedules.',
  'Client shall provide Road Permit / e-Way support directly to the material vendor, if applicable.',
  'Gen Solar shall not be held responsible for delays caused by natural calamities, wars, strikes, embargoes, or unforeseeable Force Majeure events.',
  'All engineering & commercial information shared by Gen Solar is strictly confidential and may not be disclosed, reproduced, or circulated without written permission.',
];

String _dateDmy(String raw) {
  if (raw.trim().isNotEmpty) return raw.trim();
  final d = DateTime.now();
  return '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
}

String _validUntil() {
  final d = DateTime.now().add(const Duration(days: 21));
  return '${d.day.toString().padLeft(2, '0')} ${kMonthShort[d.month - 1]} ${d.year} (21 days from the date of issue)';
}

pw.MemoryImage? _decodeB64Img(String b64) {
  if (b64.trim().isEmpty) return null;
  try {
    final clean = b64.contains(',') ? b64.split(',').last : b64;
    final bytes = base64Decode(clean.trim());
    if (bytes.isEmpty) return null;
    return pw.MemoryImage(bytes);
  } catch (_) {
    return null;
  }
}

/// Builds the exact 7-page Full DPR (Estimator & Give a Quotation) or exact 5-page Proposal (Quick Estimator).
Future<Uint8List> buildQuotationPdf(
  Quotation q, {
  required Uint8List header,
  required Uint8List footer,
  Uint8List? coverBg,
  Uint8List? stepsImg,
  Uint8List? paymentTermsImg,
  Uint8List? stampImg,
}) async {
  final p = q.i;
  final isQuick = p.quickProposal;
  final totalPages = isQuick ? 5 : 7;
  final headerImg = pw.MemoryImage(header);
  final footerImg = pw.MemoryImage(footer);
  final coverMemory = (coverBg != null && coverBg.isNotEmpty) ? pw.MemoryImage(coverBg) : null;
  final stepsMemory = (stepsImg != null && stepsImg.isNotEmpty) ? pw.MemoryImage(stepsImg) : null;
  final payMemory = (paymentTermsImg != null && paymentTermsImg.isNotEmpty) ? pw.MemoryImage(paymentTermsImg) : null;
  final stampMemory = (stampImg != null && stampImg.isNotEmpty) ? pw.MemoryImage(stampImg) : null;
  final siteBeforeImg = _decodeB64Img(p.siteBeforeB64);
  final siteAfterImg = _decodeB64Img(p.siteAfterB64);

  final fReg = pw.Font.helvetica();
  final fBold = pw.Font.helveticaBold();
  final fMono = pw.Font.courierBold();

  // Whole-number kW everywhere in PDF (5 KW, 6 KW — never 5.4 or 6.2)
  final kwInt = math.max(1, q.capacityKwp.round());
  final kwStr = '$kwInt';
  final stdUpper = p.moduleStandard.toUpperCase().contains('NON') ? 'NON-DCR' : 'DCR';
  final stdNice = stdUpper == 'NON-DCR' ? 'Non-DCR' : 'DCR';
  final sysUpper = p.systemType.toUpperCase();
  final custName = p.customerName.trim().isEmpty ? 'Valued Solar Customer' : p.customerName.trim();
  final custMobile = p.customerMobile.trim().isEmpty ? 'Not Provided' : p.customerMobile.trim();
  final siteAddr = p.sitePlace.trim().isEmpty ? 'Hyderabad' : p.sitePlace.trim();
  final projectSizeLabel = '$kwStr KW $stdUpper $sysUpper ROOFTOP SOLAR';

  // Ensure PROJECT NAME never duplicates PROJECT SIZE
  final rawTitle = p.plantTitle.trim();
  final repeatsSize = rawTitle.isEmpty ||
      rawTitle.toUpperCase() == projectSizeLabel.toUpperCase() ||
      RegExp(r'^\d+(\.\d+)?\s*k?w\b.*rooftop\s*solar', caseSensitive: false).hasMatch(rawTitle);
  final projectName = repeatsSize ? '${custName.toUpperCase()} SOLAR POWER PLANT' : rawTitle.toUpperCase();

  final refNo = p.quoteNumber.trim().isEmpty ? 'GS-001' : p.quoteNumber.trim();
  final dateStr = _dateDmy(p.dateLabel);
  final validStr = _validUntil();
  final roofSqft = math.max(85, (kwInt * 51).round());
  final repName = p.preparedBy.trim().isEmpty ? 'Sales Manager' : p.preparedBy.trim();
  final repPhone = p.preparedByMobile.trim().isEmpty ? '+91 95333 34645' : '+91 ${p.preparedByMobile.trim()}';
  final dailyAvg = (q.annualGen / 365.0).toStringAsFixed(1);
  final monthlyAvg = (q.annualGen / 12.0).round();

  String rs(num v) => 'Rs. ${groupIndian(v.round())}';

  pw.Text t(
    String s, {
    double size = 8.0,
    pw.FontWeight weight = pw.FontWeight.normal,
    PdfColor color = _slate,
    pw.TextAlign align = pw.TextAlign.left,
    pw.Font? font,
    double? lineSpacing,
  }) =>
      pw.Text(
        cleanText(s),
        textAlign: align,
        style: pw.TextStyle(
          font: font ?? (weight == pw.FontWeight.bold ? fBold : fReg),
          fontSize: size,
          color: color,
          lineSpacing: lineSpacing,
        ),
      );

  pw.Widget greenBar(String title, {double padV = 3.8}) => pw.Container(
        width: double.infinity,
        color: _green,
        padding: pw.EdgeInsets.symmetric(horizontal: 7, vertical: padV),
        child: t(title, size: 8.4, weight: pw.FontWeight.bold, color: PdfColors.white),
      );

  pw.Widget kvGrid(List<List<String>> rows, {double col1W = 156, double padV = 4.4, double fontSize = 8.0}) => pw.Table(
        border: pw.TableBorder.all(color: _border, width: 0.5),
        columnWidths: {
          0: pw.FixedColumnWidth(col1W),
          1: const pw.FlexColumnWidth(),
        },
        children: [
          for (final r in rows)
            pw.TableRow(
              children: [
                pw.Container(
                  color: _cellShade,
                  padding: pw.EdgeInsets.symmetric(horizontal: 6.5, vertical: padV),
                  child: t(r[0], size: fontSize, weight: pw.FontWeight.bold, color: _slate),
                ),
                pw.Container(
                  color: PdfColors.white,
                  padding: pw.EdgeInsets.symmetric(horizontal: 6.5, vertical: padV),
                  child: t(r[1], size: fontSize, color: _slate),
                ),
              ],
            ),
        ],
      );

  pw.Widget dotBullet(String text, {double leftPad = 14, double size = 7.9, double bottom = 2.6, double? lineSpacing}) =>
      pw.Padding(
        padding: pw.EdgeInsets.only(left: leftPad, bottom: bottom),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(width: 9, child: t('*', size: size, weight: pw.FontWeight.bold, color: _ink)),
            pw.Expanded(child: t(text, size: size, color: _slate, lineSpacing: lineSpacing)),
          ],
        ),
      );

  pw.Widget dashBullet(String text, {double size = 7.85, double bottom = 2.6, double? lineSpacing}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: 4, bottom: bottom),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(width: 8, child: t('-', size: size, color: _ink)),
            pw.Expanded(child: t(text, size: size, color: _slate, lineSpacing: lineSpacing)),
          ],
        ),
      );

  /// Official old-blue circular GENESIS POWERONICS / GENSOLAR corporate rubber stamp.
  pw.Widget gensolarStampWidget({double size = 78}) {
    if (stampMemory != null) {
      return pw.SizedBox(
        width: size,
        height: size,
        child: pw.Image(stampMemory, fit: pw.BoxFit.contain),
      );
    }
    return pw.Transform.rotate(
      angle: -0.12,
      child: pw.Container(
        width: size,
        height: size,
        decoration: pw.BoxDecoration(
          shape: pw.BoxShape.circle,
          border: pw.Border.all(color: _stampInk, width: 2.0),
        ),
        padding: const pw.EdgeInsets.all(2.4),
        child: pw.Container(
          decoration: pw.BoxDecoration(
            shape: pw.BoxShape.circle,
            border: pw.Border.all(color: _stampInk, width: 0.8),
          ),
          padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              t('GENESIS POWERONICS', size: 4.6, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
              t('HYDERABAD', size: 4.0, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
              pw.SizedBox(height: 2.5),
              pw.Container(
                width: size - 14,
                padding: const pw.EdgeInsets.symmetric(vertical: 2.8),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    top: pw.BorderSide(color: _stampInk, width: 0.9),
                    bottom: pw.BorderSide(color: _stampInk, width: 0.9),
                  ),
                ),
                child: t('GENSOLAR', size: 9.2, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
              ),
              pw.SizedBox(height: 2.5),
              t('INDIA PVT. LTD.', size: 4.3, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }

  /// Authentic handwritten cursive fountain-pen calligraphy signature (vector ink strokes — NOT plain typed name text).
  pw.Widget handwrittenSignatureWidget(String seedName, {double width = 166, double height = 48}) {
    final clean = (seedName.trim().isEmpty ? 'GENSOLAR' : seedName.trim()).toUpperCase();
    var h = 2166136261;
    for (var i = 0; i < clean.length; i++) {
      h ^= clean.codeUnitAt(i);
      h = (h * 16777619) & 0x7FFFFFFF;
    }
    double rand(int n) {
      final v = math.sin(h * 0.0017 + n * 12.9898) * 43758.5453;
      return v - v.floorToDouble();
    }

    final capTopY = 20.0 + rand(1) * 10.0;
    final capLoopW = 28.0 + rand(2) * 10.0;
    final initPts = <(double, double, double)>[
      (46, 108, 1.3),
      (34, 94, 1.7),
      (26, 66, 2.0),
      (40, capTopY + 12, 2.2),
      (64 + capLoopW * 0.4, capTopY, 1.8),
      (74 + capLoopW * 0.5, capTopY + 24, 1.5),
      (52, 64, 2.1),
      (36, 96, 2.3),
      (56, 104, 1.8),
      (84, 84, 1.4),
    ];

    final bodyPts = <(double, double, double)>[(80, 86, 1.4)];
    var cx = 86.0;
    final peakCount = 11 + (rand(3) * 4).floor();
    final tallIdx1 = 2 + (rand(4) * 2).floor();
    final descIdx = 5 + (rand(5) * 2).floor();
    final tallIdx2 = 8 + (rand(6) * 2).floor();

    for (var i = 0; i < peakCount; i++) {
      final stepX = 16.0 + rand(10 + i) * 9.0;
      final baseY = 92.0 + (rand(30 + i) - 0.5) * 7.0;
      if (i == tallIdx1 || i == tallIdx2) {
        bodyPts.add((cx + stepX * 0.45, 34.0 + rand(50 + i) * 12.0, 1.3));
        bodyPts.add((cx + stepX * 0.72, 28.0 + rand(60 + i) * 10.0, 1.15));
        bodyPts.add((cx + stepX * 0.55, 62.0, 2.0));
        bodyPts.add((cx + stepX, baseY, 1.8));
      } else if (i == descIdx) {
        bodyPts.add((cx + stepX * 0.35, 74.0, 1.4));
        bodyPts.add((cx + stepX * 0.52, 126.0 + rand(70 + i) * 10.0, 1.9));
        bodyPts.add((cx + stepX * 0.28, 132.0 + rand(75 + i) * 6.0, 1.2));
        bodyPts.add((cx + stepX * 0.95, 86.0, 1.35));
      } else {
        final crestH = 14.0 + rand(80 + i) * 15.0;
        bodyPts.add((cx + stepX * 0.42, baseY - crestH, 1.25));
        bodyPts.add((cx + stepX, baseY, 1.85));
      }
      cx += stepX;
    }
    bodyPts.add((cx + 22, 80.0 - rand(95) * 10.0, 1.4));
    bodyPts.add((cx + 52, 72.0 - rand(96) * 8.0, 1.05));
    bodyPts.add((cx + 74, 68.0, 0.75));

    final flourishEnd = math.min(488.0, cx + 62.0);
    final flourish = <(double, double, double)>[
      (54, 124, 1.0),
      (145, 117, 1.65),
      (255, 114, 1.45),
      (flourishEnd * 0.86, 116, 1.15),
      (flourishEnd, 110, 0.75),
    ];

    final crossX = 86.0 + tallIdx1 * 20.0;
    final accent = <(double, double, double)>[
      (crossX - 18, 52, 1.15),
      (crossX + 26, 46, 1.4),
      (crossX + 58, 43, 0.9),
    ];

    return pw.CustomPaint(
      size: PdfPoint(width, height),
      painter: (PdfGraphics canvas, PdfPoint size) {
        double sx(double x) => (x / 520.0) * size.x;
        double sy(double y) => size.y - (y / 160.0) * size.y;

        void drawSmooth(List<(double, double, double)> pts, double scaleW) {
          if (pts.length < 2) return;
          canvas
            ..setStrokeColor(_sigInk)
            ..setLineCap(PdfLineCap.round)
            ..setLineJoin(PdfLineJoin.round);
          for (var i = 1; i < pts.length; i++) {
            final p0 = pts[i - 1];
            final p1 = pts[i];
            final prev = i > 1 ? pts[i - 2] : p0;
            final next = i + 1 < pts.length ? pts[i + 1] : p1;
            final x0 = sx(p0.$1);
            final y0 = sy(p0.$2);
            final x1 = sx(p1.$1);
            final y1 = sy(p1.$2);
            final c1x = x0 + (x1 - sx(prev.$1)) / 6.0;
            final c1y = y0 + (y1 - sy(prev.$2)) / 6.0;
            final c2x = x1 - (sx(next.$1) - x0) / 6.0;
            final c2y = y1 - (sy(next.$2) - y0) / 6.0;
            canvas
              ..setLineWidth(((p0.$3 + p1.$3) * 0.5) * scaleW)
              ..moveTo(x0, y0)
              ..curveTo(c1x, c1y, c2x, c2y, x1, y1)
              ..strokePath();
          }
        }

        drawSmooth(initPts, 1.0);
        drawSmooth(bodyPts, 0.96);
        drawSmooth(flourish, 0.84);
        drawSmooth(accent, 0.82);
      },
    );
  }

  /// 2-row Signature Table with GENSOLAR Stamp + Handwritten Cursive Signature.
  pw.Widget signatureBlock({double companyH = 82, double clientH = 56}) {
    return pw.Table(
      border: pw.TableBorder.all(color: _border, width: 0.55),
      columnWidths: const {
        0: pw.FixedColumnWidth(156),
        1: pw.FlexColumnWidth(),
      },
      children: [
        pw.TableRow(
          children: [
            pw.Container(
              height: companyH,
              color: _cellShade,
              alignment: pw.Alignment.centerLeft,
              padding: const pw.EdgeInsets.symmetric(horizontal: 7),
              child: t('For GENESIS POWERONICS INDIA PVT. LTD.', size: 8.0, weight: pw.FontWeight.bold, color: _ink),
            ),
            pw.Container(
              height: companyH,
              color: PdfColors.white,
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      mainAxisAlignment: pw.MainAxisAlignment.center,
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        handwrittenSignatureWidget(repName, width: 168, height: 48),
                        pw.SizedBox(height: 1),
                        pw.Container(width: 152, height: 0.75, color: _sigInk),
                        pw.SizedBox(height: 3.5),
                        t('Authorized Signatory (GENSOLAR)', size: 7.5, weight: pw.FontWeight.bold, color: _slate),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 8),
                  gensolarStampWidget(size: math.min(84, companyH - 10)),
                ],
              ),
            ),
          ],
        ),
        pw.TableRow(
          children: [
            pw.Container(
              height: clientH,
              color: _cellShade,
              alignment: pw.Alignment.centerLeft,
              padding: const pw.EdgeInsets.symmetric(horizontal: 7),
              child: t('Client acceptance and approval', size: 8.0, weight: pw.FontWeight.bold, color: _ink),
            ),
            pw.Container(
              height: clientH,
              color: PdfColors.white,
              alignment: pw.Alignment.centerLeft,
              padding: const pw.EdgeInsets.symmetric(horizontal: 10),
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  t('Client Name: $custName', size: 8.0, color: _slate),
                  pw.SizedBox(height: 9),
                  t('Signature and Date: _______________________________', size: 8.0, color: _slate),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  final doc = pw.Document(
    title: cleanText('$projectName - ${isQuick ? 'Proposal' : 'DPR'}'),
    author: kCompanyName,
  );

  void addLetterheadPage(int pageNum, pw.Widget body) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox(
          width: PdfPageFormat.a4.width,
          height: PdfPageFormat.a4.height,
          child: pw.Stack(
            children: [
              // Top letterhead logo centered
              pw.Positioned(
                top: 9,
                left: 0,
                right: 0,
                child: pw.Center(child: pw.Image(headerImg, width: 312, height: 35, fit: pw.BoxFit.contain)),
              ),
              // Ref | Page X of N
              pw.Positioned(
                top: 47,
                left: 0,
                right: 42,
                child: pw.Align(
                  alignment: pw.Alignment.centerRight,
                  child: t('Ref: $refNo  |  Page $pageNum of $totalPages', size: 7.5, color: _grayLabel),
                ),
              ),
              // Full-bleed bottom letterhead footer
              pw.Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: pw.Image(footerImg, width: PdfPageFormat.a4.width, height: 100, fit: pw.BoxFit.fill),
              ),
              // Body region between header and footer (678 pt budget)
              pw.Positioned(
                top: 60,
                left: 42,
                right: 42,
                bottom: 102,
                child: body,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // PAGE 1 — EXACT REFERENCE COVER PAGE
  // ===========================================================================
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) {
        const w = 595.28;
        const h = 841.89;
        return pw.SizedBox(
          width: w,
          height: h,
          child: pw.Stack(
            children: [
              if (coverMemory != null)
                pw.Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: pw.Image(coverMemory, width: w, height: h, fit: pw.BoxFit.fill),
                )
              else
                pw.Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  bottom: 0,
                  child: pw.Container(color: _coverBgMask),
                ),
              if (isQuick)
                pw.Positioned(
                  left: 306,
                  top: 374,
                  child: pw.Container(
                    width: 260,
                    height: 118,
                    color: _coverBgMask,
                    alignment: pw.Alignment.center,
                    child: t('PROPOSAL', size: 32, weight: pw.FontWeight.bold, color: _green),
                  ),
                ),
              // 5 cover lines inside yellow-gold rounded box
              pw.Positioned(
                left: 28,
                top: 564,
                child: pw.SizedBox(
                  width: 400,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      for (final row in [
                        ['PROJECT NAME', projectName, true],
                        ['PROJECT SIZE', projectSizeLabel, true],
                        ['CUSTOMER NAME', custName.toUpperCase(), true],
                        ['MOBILE NUMBER', custMobile, true],
                        ['ADDRESS', siteAddr, false],
                      ])
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(bottom: 13.5),
                          child: pw.Row(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.SizedBox(width: 106, child: t(row[0] as String, size: 9.4, font: fMono, color: _ink)),
                              pw.SizedBox(width: 12, child: t(':', size: 9.4, font: fMono, color: _ink)),
                              pw.Expanded(
                                child: t(
                                  row[1] as String,
                                  size: 9.4,
                                  font: (row[2] as bool) ? fMono : fReg,
                                  color: _ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // Bottom-right DATE on dark green bottom bar
              pw.Positioned(
                right: 22,
                bottom: 24,
                child: t('DATE: $dateStr', size: 10.5, weight: pw.FontWeight.bold, color: PdfColors.white),
              ),
            ],
          ),
        );
      },
    ),
  );

  // ===========================================================================
  // PAGE 2 — PROPOSAL DETAILS & ABOUT GEN SOLAR (CALIBRATED: ZERO BOTTOM GAP)
  // ===========================================================================
  pw.Widget aboutSub(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6.5, bottom: 2.5),
        child: t(s, size: 8.7, weight: pw.FontWeight.bold, color: _green),
      );
  pw.Widget aboutPara(String s, {bool indent = true}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: indent ? 14 : 0, bottom: 4.0),
        child: t(s, size: 8.35, color: _slate, lineSpacing: 1.8),
      );

  addLetterheadPage(
    2,
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (isQuick)
          pw.Container(
            width: double.infinity,
            color: _green,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: t('PROPOSAL', size: 14.5, weight: pw.FontWeight.bold, color: PdfColors.white),
          )
        else
          pw.Container(
            width: double.infinity,
            color: _green,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6.5),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                t('25 YEARS OF GENESIS POWERONICS EXCELLENCE | SOLAR PV PROPOSAL', size: 7.0, weight: pw.FontWeight.bold, color: _gold),
                pw.SizedBox(height: 2.5),
                t('DETAILED PROJECT REPORT', size: 14.5, weight: pw.FontWeight.bold, color: PdfColors.white),
              ],
            ),
          ),
        pw.SizedBox(height: 6),
        greenBar('PROPOSAL DETAILS'),
        kvGrid([
          ['Consumer category and phase', '${p.consumerCategory}, ${p.phaseType}'],
          ['Estimated roof footprint', '~$roofSqft sq. Ft'],
          ['Offer valid until', validStr],
        ], padV: 4.6, fontSize: 8.2),
        pw.SizedBox(height: 8),
        greenBar('ABOUT GEN SOLAR - GO SOLAR. GO SMART. GO GEN SOLAR.'),
        aboutSub('Go Solar. Go Smart. Go Gen Solar'),
        aboutPara("At Gen Solar, we believe clean energy should be simple, affordable, and within everyone's reach. Our mission is to make solar power not just a choice, but the smart choice for homes and businesses everywhere. Gen Solar is powered by the strong legacy of Genesis Poweronics, a trusted name in energy solutions for over 25 years."),
        aboutSub('A Legacy of Power, A Vision for Change'),
        aboutPara('For more than two decades, Genesis Poweronics has delivered reliable power solutions across India. Over time, the company expanded into IT, real estate, and wellness, always guided by innovation, quality, and trust. That deep expertise in energy naturally inspired the next big step: a cleaner, brighter future. This vision gave birth to Gen Solar, a Genesis Poweronics venture dedicated to making solar energy the way forward.'),
        aboutSub('Our Solar Solutions'),
        aboutPara('We provide end-to-end solar energy systems, tailored to your needs:', indent: false),
        dotBullet('Expert consultation and system design', leftPad: 22, size: 8.2, bottom: 2.5),
        dotBullet('Quality procurement and hassle-free installation', leftPad: 22, size: 8.2, bottom: 2.5),
        dotBullet('Reliable after-sales service and long-term support', leftPad: 22, size: 8.2, bottom: 3.5),
        aboutSub('Every Project Is:'),
        dotBullet('Built with Tier 1 global components for maximum efficiency and durability', leftPad: 22, size: 8.2, bottom: 2.5),
        dotBullet('Managed by our in-house specialists to ensure accountability and excellence', leftPad: 22, size: 8.2, bottom: 2.5),
        dotBullet('Backed by 24x7 customer support, giving you peace of mind for years to come', leftPad: 22, size: 8.2, bottom: 3.5),
        aboutSub('Gen Solar The Value We Deliver'),
        aboutPara('Choosing Gen Solar is not just about going green. It is also about creating a long-term financial asset. With our systems, you can:', indent: false),
        dotBullet('Earn over 30% ROI annually', leftPad: 22, size: 8.2, bottom: 2.5),
        dotBullet('Break even in just 3 to 4 years', leftPad: 22, size: 8.2, bottom: 2.5),
        dotBullet('Keep saving for decades ahead', leftPad: 22, size: 8.2, bottom: 3.5),
        aboutPara('And with our flexible financing and zero-cost EMI options, solar becomes affordable from day one.', indent: false),
        aboutSub('Gen Solar Smart Technology, Better Service'),
        aboutPara('Our solar systems come with intelligent monitoring tools so you can track your energy generation, usage, and savings in real time. With the upcoming Gen Solar mobile app, you will have full control of your system anytime, anywhere. We are also backed by a pan-India service network, with issues typically resolved within 24 to 48 hours, because your peace of mind matters to us.'),
        aboutSub('Our Mission'),
        aboutPara("To accelerate India's clean energy transition by delivering reliable, transparent, high-efficiency solar power systems backed by engineering integrity and lifetime support."),
        aboutSub('Our Vision'),
        aboutPara('To empower every Indian home, business and institution with energy independence through world-class solar technology, honest pricing and trusted 25-year performance.'),
      ],
    ),
  );

  // ===========================================================================
  // PAGE 3 — BOTH MODES: STEPS TO GO SOLAR + COMMERCIAL PRICE SCHEDULE
  //          + SUBSIDY NOTES + TERMS & CONDITIONS + BANK DETAILS
  //          FULL MODE ALSO HAS: ANNEXURE A AT BOTTOM OF PAGE 3
  // ===========================================================================
  final priceRows = <(String, String, bool, bool)>[
    ('System Size', '$kwStr KW', false, false),
    ('Basic system price (supply, installation and commissioning)', rs(q.basicCost), false, false),
    ('Composite GST (${p.gstPercent.toStringAsFixed(1)}%)', '+ ${rs(q.gstAmount)}', false, false),
    ('Total contract value (inclusive of GST)', rs(q.grossCost), true, false),
    ('Less: PM Surya Ghar central subsidy (direct DBT to customer)', q.subsidy > 0 ? '- ${rs(q.subsidy)}' : 'Rs. 0 (Not Applicable)', false, false),
    ('EFFECTIVE NET CUSTOMER INVESTMENT', rs(q.netPayable), true, true),
  ];

  final priceTable = pw.Center(
    child: pw.SizedBox(
      width: isQuick ? 445 : 395,
      child: pw.Table(
        border: pw.TableBorder.all(color: _border, width: 0.5),
        columnWidths: const {
          0: pw.FlexColumnWidth(2.6),
          1: pw.FlexColumnWidth(1.1),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: _green),
            children: [
              pw.Padding(
                padding: pw.EdgeInsets.symmetric(horizontal: 7, vertical: isQuick ? 5.5 : 4.5),
                child: t('Description', size: isQuick ? 8.4 : 8.0, weight: pw.FontWeight.bold, color: PdfColors.white),
              ),
              pw.Padding(
                padding: pw.EdgeInsets.symmetric(horizontal: 7, vertical: isQuick ? 5.5 : 4.5),
                child: t('Amount (INR)', size: isQuick ? 8.4 : 8.0, weight: pw.FontWeight.bold, color: PdfColors.white, align: pw.TextAlign.right),
              ),
            ],
          ),
          for (final r in priceRows)
            pw.TableRow(
              decoration: pw.BoxDecoration(color: r.$4 ? _green : PdfColors.white),
              children: [
                pw.Padding(
                  padding: pw.EdgeInsets.symmetric(horizontal: 7, vertical: isQuick ? 5.2 : 4.2),
                  child: t(
                    r.$1,
                    size: isQuick ? 8.2 : 7.8,
                    weight: (r.$3 || r.$4) ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: r.$4 ? PdfColors.white : _ink,
                  ),
                ),
                pw.Padding(
                  padding: pw.EdgeInsets.symmetric(horizontal: 7, vertical: isQuick ? 5.2 : 4.2),
                  child: t(
                    r.$2,
                    size: isQuick ? 8.2 : 7.8,
                    weight: (r.$3 || r.$4) ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: r.$4 ? PdfColors.white : _ink,
                    align: pw.TextAlign.right,
                  ),
                ),
              ],
            ),
        ],
      ),
    ),
  );

  addLetterheadPage(
    3,
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        t('STEPS TO GO SOLAR', size: 8.6, weight: pw.FontWeight.bold, color: _green),
        pw.SizedBox(height: 4),
        if (stepsMemory != null) ...[
          pw.Image(stepsMemory, width: 511, height: isQuick ? 142 : 122, fit: pw.BoxFit.contain),
          pw.SizedBox(height: isQuick ? 12 : 7),
        ],
        greenBar('COMMERCIAL PRICE SCHEDULE (INR)'),
        pw.SizedBox(height: isQuick ? 9 : 6),
        priceTable,
        pw.SizedBox(height: isQuick ? 14 : 9),
        t('Important Pricing and PM Surya Ghar Subsidy Notes', size: isQuick ? 8.5 : 8.0, weight: pw.FontWeight.bold, color: _green),
        pw.SizedBox(height: isQuick ? 5 : 3.5),
        dashBullet('PM Surya Ghar subsidy (residential DCR): Rs. 30,000 (1 kW), Rs. 60,000 (2 kW), Rs. 78,000 fixed (3 kW and above); RWA society: Rs. 18,000 per kW.', size: isQuick ? 8.1 : 7.6, bottom: isQuick ? 4.0 : 2.5, lineSpacing: 1.5),
        dashBullet('The subsidy is credited directly to the customer bank account by DBT after the DISCOM commissioning inspection.', size: isQuick ? 8.1 : 7.6, bottom: isQuick ? 10 : 6, lineSpacing: 1.5),
        greenBar('TERMS & CONDITIONS'),
        pw.SizedBox(height: isQuick ? 8 : 5),
        for (final b in _kPage3TermsBullets) dotBullet(b, leftPad: 10, size: isQuick ? 8.15 : 7.6, bottom: isQuick ? 5.5 : 3.0, lineSpacing: 1.5),
        pw.SizedBox(height: isQuick ? 8 : 3),
        if (isQuick)
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(9),
            decoration: pw.BoxDecoration(
              color: _bankFill,
              border: pw.Border.all(color: _green, width: 0.9),
            ),
            child: t(_kPage3BankLine, size: 8.2, weight: pw.FontWeight.bold, color: _ink, lineSpacing: 1.7),
          )
        else ...[
          t(_kPage3BankLine, size: 7.55, weight: pw.FontWeight.bold, color: _ink, lineSpacing: 1.4),
          pw.SizedBox(height: 9),
          greenBar('ANNEXURE A - SOLAR PV MODULES'),
          kvGrid([
            ['Manufacturer / make', 'WAAREE / PREMIER'],
            ['Rated WP', '${p.panelWp} Wp $stdNice bifacial'],
            ['Quantity', '${p.panelCount}'],
            ['Product warranty', '12 years manufacturer warranty'],
            ['Performance warranty', '30 years linear output (<=2% in year 1, <0.45% per year thereafter)'],
          ], col1W: 152, padV: 4.5, fontSize: 7.9),
        ],
      ],
    ),
  );

  // Shared builder for Complete Scope of Work (11+7 points) + Structured 4-Section Terms & Conditions on Page 4 (Quick) / Page 6 (Full)
  void addScopeAndTermsPage(int pageNum) {
    addLetterheadPage(
      pageNum,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('SCOPE OF WORK', padV: 2.8),
          pw.SizedBox(height: 3.5),
          t('A. Handled by Gen Solar (Turnkey EPC)', size: 7.6, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 2.2),
          for (final b in _kScopeGenSolar) dashBullet(b, size: 6.75, bottom: 1.55, lineSpacing: 1.12),
          pw.SizedBox(height: 3.5),
          t('B. Handled by Client', size: 7.6, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 2.2),
          for (final b in _kScopeClient) dashBullet(b, size: 6.75, bottom: 1.55, lineSpacing: 1.12),
          pw.SizedBox(height: 4.5),
          greenBar('TERMS & CONDITIONS', padV: 2.8),
          pw.SizedBox(height: 3.5),
          t('1. Warranty Details', size: 7.45, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 1.5),
          t('Solar PV Modules:', size: 7.0, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 1.2),
          for (final b in _kPage6ModuleSubs) dotBullet(b, leftPad: 16, size: 6.7, bottom: 1.35, lineSpacing: 1.1),
          for (final b in _kPage6WarrantyBullets) dotBullet(b, leftPad: 6, size: 6.7, bottom: 1.35, lineSpacing: 1.1),
          pw.SizedBox(height: 2.5),
          t('2. Warranty Exclusions', size: 7.45, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 1.5),
          for (final b in _kPage6ExclusionsBullets) dotBullet(b, leftPad: 6, size: 6.7, bottom: 1.35, lineSpacing: 1.1),
          pw.SizedBox(height: 2.5),
          t('3. Client Responsibilities', size: 7.45, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 1.5),
          for (final b in _kPage6ClientRespBullets) dotBullet(b, leftPad: 6, size: 6.7, bottom: 1.35, lineSpacing: 1.1),
          pw.SizedBox(height: 2.5),
          t('4. General, Force Majeure & Confidentiality Clauses', size: 7.45, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 1.5),
          for (final b in _kPage7ClosingBullets) dotBullet(b, leftPad: 6, size: 6.7, bottom: 1.35, lineSpacing: 1.1),
        ],
      ),
    );
  }

  if (isQuick) {
    // =========================================================================
    // QUICK MODE PAGE 4 OF 5 — COMPLETE SCOPE OF WORK + ALL TERMS & CONDITIONS
    // =========================================================================
    addScopeAndTermsPage(4);

    // =========================================================================
    // QUICK MODE PAGE 5 OF 5 — PAYMENT TERMS + HIGHLIGHTS + CONTACT & STAMP/SIGN
    // =========================================================================
    final lifetime25Yr = q.yearly.isNotEmpty ? q.yearly.last.cumulativeSavings : q.annualSavings * 25.0;
    final paybackStr = q.payback != null ? '${q.payback!.toStringAsFixed(1)} Years' : '3.5 - 4.0 Years';
    addLetterheadPage(
      5,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('PAYMENT TERMS AND PROJECT EXECUTION TIMELINE', padV: 4.5),
          pw.SizedBox(height: 10),
          if (payMemory != null) ...[
            pw.Center(child: pw.Image(payMemory, width: 498, height: 102, fit: pw.BoxFit.contain)),
            pw.SizedBox(height: 7),
          ],
          pw.Center(
            child: t(
              'Note: Payments are to be made as per project milestones. Any additional civil or electrical work (if required) will be charged separately.',
              size: 8.1,
              color: _slate,
              align: pw.TextAlign.center,
            ),
          ),
          pw.SizedBox(height: 14),
          greenBar('SYSTEM & PERFORMANCE HIGHLIGHTS', padV: 4.5),
          kvGrid([
            ['Solar System Capacity', '$kwStr kW $stdNice (${p.systemType}, ${p.phaseType})'],
            ['Modules & Inverter', '${p.panelCount} x ${p.panelWp} Wp Tier-1 Bifacial | $kwStr kW Polycab / Solis Wi-Fi'],
            ['Est. Generation & Savings', '$dailyAvg kWh/day (~${groupIndian(monthlyAvg)} kWh/mo) | ${rs(q.annualSavings)}/year'],
            ['Payback & 25-Year Savings', '$paybackStr | Est. 25-Yr Savings: ${rs(lifetime25Yr)}'],
            ['Subsidy & Net Investment', '${q.subsidy > 0 ? 'PM Surya Ghar: ${rs(q.subsidy)}' : 'Standard Commercial / Non-DCR'} | Net Payable: ${rs(q.netPayable)}'],
          ], col1W: 156, padV: 5.8, fontSize: 8.15),
          pw.SizedBox(height: 14),
          greenBar('CONTACT AND NEXT STEPS', padV: 4.5),
          kvGrid([
            ['Project representative', repName],
            ['Mobile number', repPhone],
            ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
          ], col1W: 156, padV: 6.8, fontSize: 8.3),
          pw.SizedBox(height: 14),
          signatureBlock(companyH: 106, clientH: 68),
        ],
      ),
    );
  } else {
    // =========================================================================
    // FULL MODE PAGE 4 OF 7 — ANNEXURE B, ANNEXURE C & CRISP BORDERED BOM TABLE
    // =========================================================================
    addLetterheadPage(
      4,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('ANNEXURE B - SOLAR INVERTER DETAILS'),
          kvGrid([
            ['Manufacturer / make', 'Polycab / Solis'],
            ['Quantity', '1 unit'],
            ['AC capacity rating', '$kwStr kW (${p.systemType})'],
            ['Phase', p.phaseType],
            ['Monitoring', 'Wi-Fi cloud monitoring app'],
            ['Warranty', '8 years standard manufacturer warranty'],
          ], col1W: 152, padV: 4.1, fontSize: 7.9),
          pw.SizedBox(height: 7.5),
          greenBar('ANNEXURE C - MODULE MOUNTING STRUCTURE (MMS)'),
          kvGrid([
            ['Structure type', 'Flat roof - regular (6x8 south-north elevated)'],
            ['Orientation and tilt angle', 'True south facing, 15 degrees (site-adapted)'],
            ['Wind speed resistance', 'Up to 150 kmph'],
            ['Lower end clearance', '100 mm standard / 6 ft south - 8 ft north (elevated)'],
            ['Material', 'Hot-dip galvanized iron (HDGI) structure'],
            ['Structural warranty', '5 years warranty'],
          ], col1W: 152, padV: 4.1, fontSize: 7.9),
          pw.SizedBox(height: 7.5),
          greenBar('BILL OF MATERIALS (BOM) - BALANCE OF SYSTEM'),
          pw.SizedBox(height: 4.5),
          t('The modules, the inverter and the mounting structure are described in Annexures A, B and C.', size: 7.75, color: _muted),
          pw.SizedBox(height: 4.5),
          pw.Table(
            border: pw.TableBorder.all(color: _borderDark, width: 0.6),
            columnWidths: const {
              0: pw.FixedColumnWidth(30),
              1: pw.FixedColumnWidth(92),
              2: pw.FlexColumnWidth(),
              3: pw.FixedColumnWidth(58),
              4: pw.FixedColumnWidth(88),
            },
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: _green),
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4.8),
                    child: t('S.No', size: 7.7, weight: pw.FontWeight.bold, color: PdfColors.white, align: pw.TextAlign.center),
                  ),
                  for (final h in const ['Component', 'Specification', 'Make', 'Qty'])
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.8),
                      child: t(h, size: 7.7, weight: pw.FontWeight.bold, color: PdfColors.white),
                    ),
                ],
              ),
              for (var idx = 0; idx < q.bom.length; idx++)
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: idx.isOdd ? _zebra : PdfColors.white),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4.3),
                      child: t('${q.bom[idx].slNo}', size: 7.5, weight: pw.FontWeight.bold, color: _slate, align: pw.TextAlign.center),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.3),
                      child: t(q.bom[idx].component, size: 7.5, weight: pw.FontWeight.bold, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.3),
                      child: t(q.bom[idx].specification, size: 7.4, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.3),
                      child: t(q.bom[idx].make, size: 7.4, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.3),
                      child: t(q.bom[idx].qty, size: 7.4, color: _slate),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );

    // =========================================================================
    // FULL MODE PAGE 5 OF 7 — CHARTS (ALL Y1..Y25 LABELED) & PAYMENT TERMS
    // =========================================================================
    pw.Widget monthlyChart() {
      final maxVal = q.monthly.fold<double>(250, (m, pt) => math.max(m, math.max(pt.usageKwh, pt.solarKwh)));
      final step = ((maxVal / 4 / 50).ceil() * 50).clamp(50, 100000);
      final ceilMax = (step * 4).toDouble();
      const chartH = 152.0;

      return pw.Container(
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _border, width: 0.7), color: PdfColors.white),
        padding: const pw.EdgeInsets.fromLTRB(6, 8, 8, 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.SizedBox(
              width: 30,
              height: chartH + 15,
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i <= 4; i++)
                    t(groupIndian((ceilMax * (1 - i / 4)).round()), size: 6.4, color: _grayLabel),
                  pw.SizedBox(height: 11),
                ],
              ),
            ),
            pw.SizedBox(width: 5),
            pw.Expanded(
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  for (final m in q.monthly)
                    pw.Column(
                      mainAxisAlignment: pw.MainAxisAlignment.end,
                      children: [
                        pw.SizedBox(
                          height: chartH,
                          child: pw.Row(
                            crossAxisAlignment: pw.CrossAxisAlignment.end,
                            children: [
                              pw.Container(width: 10.5, height: ((m.usageKwh / ceilMax) * chartH).clamp(1.0, chartH), color: _barGrey),
                              pw.SizedBox(width: 1.5),
                              pw.Container(width: 10.5, height: ((m.solarKwh / ceilMax) * chartH).clamp(1.0, chartH), color: _barGreen),
                            ],
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        t(m.label, size: 6.6, weight: pw.FontWeight.bold, color: _slate),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget yearlyChart() {
      final maxVal = q.yearly.fold<double>(1000, (m, pt) => math.max(m, math.max(pt.solarKwh, pt.usageKwh)));
      final step = ((maxVal / 4 / 500).ceil() * 500).clamp(500, 1000000);
      final ceilMax = (step * 4).toDouble();
      const chartH = 152.0;

      return pw.Container(
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _border, width: 0.7), color: PdfColors.white),
        padding: const pw.EdgeInsets.fromLTRB(6, 8, 6, 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.SizedBox(
              width: 34,
              height: chartH + 15,
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i <= 4; i++)
                    t(groupIndian((ceilMax * (1 - i / 4)).round()), size: 6.4, color: _grayLabel),
                  pw.SizedBox(height: 11),
                ],
              ),
            ),
            pw.SizedBox(width: 4),
            pw.Expanded(
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  for (final yItem in q.yearly)
                    pw.Column(
                      mainAxisAlignment: pw.MainAxisAlignment.end,
                      children: [
                        pw.SizedBox(
                          height: chartH,
                          child: pw.Row(
                            crossAxisAlignment: pw.CrossAxisAlignment.end,
                            children: [
                              pw.Container(width: 5.0, height: ((yItem.solarKwh / ceilMax) * chartH).clamp(1.0, chartH), color: _barBlue),
                              pw.SizedBox(width: 0.8),
                              pw.Container(width: 5.0, height: ((yItem.usageKwh / ceilMax) * chartH).clamp(1.0, chartH), color: _barAmber),
                            ],
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        // Print EVERY year Y1, Y2, Y3 ... Y25 along the bottom axis
                        t('Y${yItem.year}', size: 5.6, weight: pw.FontWeight.bold, color: _slate),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget legendItem(PdfColor c, String label) => pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Container(width: 7, height: 7, color: c),
            pw.SizedBox(width: 4),
            t(label, size: 7.2, color: _muted),
          ],
        );

    addLetterheadPage(
      5,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          t('Estimated Energy Generation', size: 10.0, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 5),
          t('Key Energy Generation Estimates', size: 8.8, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 3.5),
          t('The provided text gives the following estimates based on a generation factor:', size: 8.1, color: _slate),
          pw.SizedBox(height: 3.5),
          dotBullet('Average Daily Generation per KW: ~4 units (kWh)  (Plant Avg: $dailyAvg kWh/day)', leftPad: 18, size: 8.1, bottom: 2.8),
          dotBullet('Average Monthly Generation per KW: ~120 units (kWh)  (Plant Avg: ${groupIndian(monthlyAvg)} kWh/mo)', leftPad: 18, size: 8.1, bottom: 7),
          t('Month-wise electricity usage vs. estimated solar generation (kWh)', size: 8.4, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 3.5),
          pw.Row(children: [
            legendItem(_barGrey, 'Grid usage (kWh)'),
            pw.SizedBox(width: 14),
            legendItem(_barGreen, 'Solar generation (kWh)'),
          ]),
          pw.SizedBox(height: 4),
          monthlyChart(),
          pw.SizedBox(height: 10),
          t('Year-wise solar generation vs. annual grid usage (years 1-25)', size: 8.4, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 3.5),
          pw.Row(children: [
            legendItem(_barBlue, 'Solar generation (kWh)'),
            pw.SizedBox(width: 14),
            legendItem(_barAmber, 'Annual grid usage (kWh)'),
          ]),
          pw.SizedBox(height: 4),
          yearlyChart(),
          pw.SizedBox(height: 11),
          greenBar('PAYMENT TERMS AND PROJECT EXECUTION TIMELINE'),
          pw.SizedBox(height: 7),
          if (payMemory != null) ...[
            pw.Center(child: pw.Image(payMemory, width: 495, height: 76, fit: pw.BoxFit.contain)),
            pw.SizedBox(height: 6),
          ],
          pw.Center(
            child: t(
              'Note: Payments are to be made as per project milestones. Any additional civil or electrical work (if required) will be charged separately.',
              size: 7.7,
              color: _slate,
              align: pw.TextAlign.center,
            ),
          ),
        ],
      ),
    );

    // =========================================================================
    // FULL MODE PAGE 6 OF 7 — SCOPE OF WORK & TERMS (CALIBRATED: ZERO GAP)
    // =========================================================================
    addScopeAndTermsPage(6);

    // =========================================================================
    // FULL MODE PAGE 7 OF 7 — SITE/MAP IMAGES, CONTACT & STAMP/SIGN (REALIGNED ZERO GAP)
    // =========================================================================
    pw.Widget siteFrame(String caption, pw.MemoryImage? img, String placeholder) => pw.Expanded(
          child: pw.Container(
            height: 282,
            decoration: pw.BoxDecoration(
              color: _zebra,
              border: pw.Border.all(color: _borderDark, width: 0.7),
            ),
            child: pw.Column(
              children: [
                pw.Expanded(
                  child: pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: img != null
                        ? pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain))
                        : pw.Center(
                            child: t(placeholder, size: 7.8, color: _grayLabel, align: pw.TextAlign.center),
                          ),
                  ),
                ),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(vertical: 6),
                  decoration: const pw.BoxDecoration(
                    color: _cellShade,
                    border: pw.Border(top: pw.BorderSide(color: _border, width: 0.6)),
                  ),
                  child: t(caption, size: 7.6, weight: pw.FontWeight.bold, color: _slate, align: pw.TextAlign.center),
                ),
              ],
            ),
          ),
        );

    addLetterheadPage(
      7,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('SITE IMAGES - BEFORE & AFTER', padV: 5.0),
          pw.SizedBox(height: 12),
          pw.Row(
            children: [
              siteFrame('BEFORE INSTALLATION (SITE / ROOF)', siteBeforeImg, 'Select Site Photo from Gallery'),
              pw.SizedBox(width: 14),
              siteFrame('AFTER INSTALLATION (PLANT / MAP LAYOUT)', siteAfterImg, 'Select Plant Photo or Roof Map'),
            ],
          ),
          pw.SizedBox(height: 18),
          greenBar('CONTACT AND NEXT STEPS', padV: 5.0),
          kvGrid([
            ['Project representative', repName],
            ['Mobile number', repPhone],
            ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
          ], col1W: 156, padV: 7.5, fontSize: 8.4),
          pw.SizedBox(height: 18),
          signatureBlock(companyH: 108, clientH: 72),
        ],
      ),
    );
  }

  return doc.save();
}
