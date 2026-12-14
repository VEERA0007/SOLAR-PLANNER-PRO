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
const _coverBgMask = PdfColor.fromInt(0xFFF7F8F9);
const _stampInk = PdfColor.fromInt(0xFF164E96);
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
  'Detailed site survey, rooftop shadow assessment and south-facing solar PV engineering design.',
  'Supply of the modules, inverter, mounting structure and balance of system listed in Annexures A to C and the BOM, with serial warranty certificates.',
  'Design, fabrication and installation of the hot-dip galvanized (HDGI) module mounting structure.',
  'Complete DC and AC electrical balance-of-system installation and wiring.',
  'Dedicated earthing pits (AC, DC and lightning) and ESE / multi-spike lightning arrestor installation.',
  'End-to-end DISCOM feasibility approval, CEIG (if applicable) and bi-directional net metering liaison.',
  'Testing, commissioning, synchronization with the utility grid and mobile monitoring app handover.',
  'PM Surya Ghar Muft Bijli Yojana National Portal registration, inspection upload and subsidy claim filing (for eligible DCR systems).',
  'Post-commissioning user orientation, as-built documentation and scheduled O&M support.',
];

const List<String> _kScopeClient = [
  'Providing clear, obstruction-free rooftop access, ladder / stairway entry and safe material storage during execution.',
  'Providing construction water and single / three-phase power supply on site during installation and testing.',
  'Ensuring rooftop structural soundness and completing any pre-existing civil waterproofing before MMS installation.',
  'Furnishing timely KYC, latest electricity bill (USC / service no.), ownership proof and bank details for the DISCOM and the PM Surya Ghar portal.',
  'Paying statutory DISCOM application, net-meter cost or load enhancement charges (where billed directly by the DISCOM to the consumer).',
  'Providing active home Wi-Fi / internet connectivity near the inverter location for continuous cloud monitoring.',
];

const List<String> _kPage6ModuleSubs = [
  '5 years for material.',
  '10 years limited warranty of 90% power output.',
  '25 years limited linear performance warranty of 80% power output.',
];

const List<String> _kPage6TermsBullets = [
  "Inverter: 8 years manufacturer's warranty.",
  'BOM Materials: 1 year warranty.',
  'Workmanship: 2 years installation warranty by Gen Solar.',
  'Warranty begins from the date of commissioning.',
  'Damage due to misuse, poor maintenance, abnormal service, or unauthorized tampering.',
  'Electrical faults arising from local grid issues.',
  'Exposure to abnormal environmental conditions (acid rain, unprecedented heavy winds, floods, etc.).',
  'Provide site access and ensure readiness before project commencement.',
  'Carry out civil works if required (trenching, foundations, fencing, drainage, etc.).',
  'Provide internet connectivity at the inverter location for monitoring.',
  'Ensure regular cleaning of solar panels for optimum performance.',
  'Support with permits, approvals, and statutory clearances.',
];

const List<String> _kPage7ClosingBullets = [
  'Project commissioning dates may vary as per state-wise net-metering policy.',
  'Client shall provide Road Permit directly to the material vendor, if applicable.',
  'Gen Solar shall not be held responsible for delays caused by natural calamities, wars, strikes, embargoes, or any other unforeseeable events beyond its control.',
  'All information shared by Gen Solar during tendering or project execution is strictly confidential and may not be disclosed, reproduced, or circulated without written permission.',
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
}) async {
  final p = q.i;
  final isQuick = p.quickProposal;
  final totalPages = isQuick ? 5 : 7;
  final headerImg = pw.MemoryImage(header);
  final footerImg = pw.MemoryImage(footer);
  final coverMemory = (coverBg != null && coverBg.isNotEmpty) ? pw.MemoryImage(coverBg) : null;
  final stepsMemory = (stepsImg != null && stepsImg.isNotEmpty) ? pw.MemoryImage(stepsImg) : null;
  final payMemory = (paymentTermsImg != null && paymentTermsImg.isNotEmpty) ? pw.MemoryImage(paymentTermsImg) : null;
  final siteBeforeImg = _decodeB64Img(p.siteBeforeB64);
  final siteAfterImg = _decodeB64Img(p.siteAfterB64);

  final fReg = pw.Font.helvetica();
  final fBold = pw.Font.helveticaBold();
  final fMono = pw.Font.courierBold();
  final fSig = pw.Font.timesBoldItalic();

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
        asciiClean(s),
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

  /// Official circular GENSOLAR corporate seal drawn cleanly in PDF vector widgets.
  pw.Widget gensolarStampWidget({double size = 66}) => pw.Transform.rotate(
        angle: -0.10,
        child: pw.Container(
          width: size,
          height: size,
          decoration: pw.BoxDecoration(
            shape: pw.BoxShape.circle,
            border: pw.Border.all(color: _stampInk, width: 1.8),
          ),
          padding: const pw.EdgeInsets.all(2.4),
          child: pw.Container(
            decoration: pw.BoxDecoration(
              shape: pw.BoxShape.circle,
              border: pw.Border.all(color: _stampInk, width: 0.75),
            ),
            padding: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 3),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                t('GENESIS POWERONICS', size: 4.5, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
                t('INDIA PVT. LTD.', size: 4.3, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
                pw.SizedBox(height: 2.5),
                pw.Container(
                  width: size - 14,
                  padding: const pw.EdgeInsets.symmetric(vertical: 2.2),
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(
                      top: pw.BorderSide(color: _stampInk, width: 0.8),
                      bottom: pw.BorderSide(color: _stampInk, width: 0.8),
                    ),
                  ),
                  child: pw.Column(
                    children: [
                      t('GENSOLAR', size: 8.6, weight: pw.FontWeight.bold, color: _green, align: pw.TextAlign.center),
                      t('AUTHORIZED SEAL', size: 4.0, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
                    ],
                  ),
                ),
                pw.SizedBox(height: 2.5),
                t('* HYDERABAD *', size: 4.6, weight: pw.FontWeight.bold, color: _stampInk, align: pw.TextAlign.center),
              ],
            ),
          ),
        ),
      );

  /// 2-row Signature Table with GENSOLAR Stamp + Logged-in Person Name in Signature Format.
  pw.Widget signatureBlock({double companyH = 82, double clientH = 56}) {
    final sigFontSize = repName.length > 22 ? 12.5 : (repName.length > 16 ? 14.5 : 17.0);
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
                        t(repName, size: sigFontSize, font: fSig, color: _sigInk),
                        pw.SizedBox(height: 2),
                        pw.Container(width: 130, height: 0.9, color: _sigInk),
                        pw.SizedBox(height: 4),
                        t(repName, size: 7.8, weight: pw.FontWeight.bold, color: _slate),
                        t('Authorized Signatory (GENSOLAR)', size: 7.0, color: _grayLabel),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 8),
                  gensolarStampWidget(size: math.min(68, companyH - 10)),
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
    title: asciiClean('$projectName - ${isQuick ? 'Proposal' : 'DPR'}'),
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
                  left: 294,
                  top: 368,
                  child: pw.Container(
                    width: 285,
                    height: 132,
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
    ('Basic system price (supply, installation and commissioning)', rs(q.baseCost), false, false),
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

  // Shared builder for Scope of Work + Terms & Conditions Warranty page (Page 4 in Quick, Page 6 in Full)
  void addScopeAndTermsPage(int pageNum) {
    addLetterheadPage(
      pageNum,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('SCOPE OF WORK'),
          pw.SizedBox(height: 6),
          t('A. Handled by Gen Solar (Turnkey EPC)', size: 8.5, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 4),
          for (final b in _kScopeGenSolar) dashBullet(b, size: 7.9, bottom: 2.9, lineSpacing: 1.4),
          pw.SizedBox(height: 6),
          t('B. Handled by Client', size: 8.5, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 4),
          for (final b in _kScopeClient) dashBullet(b, size: 7.9, bottom: 2.9, lineSpacing: 1.4),
          pw.SizedBox(height: 7),
          greenBar('TERMS & CONDITIONS'),
          pw.SizedBox(height: 5),
          t('Warranty Details', size: 8.1, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3),
          t('Solar PV Modules:', size: 7.9, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 2.5),
          for (final b in _kPage6ModuleSubs) dotBullet(b, leftPad: 20, size: 7.8, bottom: 2.4),
          pw.SizedBox(height: 2.5),
          for (final b in _kPage6TermsBullets) dotBullet(b, leftPad: 6, size: 7.8, bottom: 2.5, lineSpacing: 1.35),
        ],
      ),
    );
  }

  if (isQuick) {
    // =========================================================================
    // QUICK MODE PAGE 4 OF 5 — SCOPE OF WORK + TERMS & CONDITIONS
    // =========================================================================
    addScopeAndTermsPage(4);

    // =========================================================================
    // QUICK MODE PAGE 5 OF 5 — CLOSING + PAYMENT TERMS + CONTACT & STAMP/SIGN (NO SITE IMAGES)
    // =========================================================================
    addLetterheadPage(
      5,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (final b in _kPage7ClosingBullets) dotBullet(b, leftPad: 6, size: 8.4, bottom: 6.5, lineSpacing: 1.7),
          pw.SizedBox(height: 12),
          greenBar('PAYMENT TERMS AND PROJECT EXECUTION TIMELINE', padV: 4.5),
          pw.SizedBox(height: 10),
          if (payMemory != null) ...[
            pw.Center(child: pw.Image(payMemory, width: 495, height: 92, fit: pw.BoxFit.contain)),
            pw.SizedBox(height: 8),
          ],
          pw.Center(
            child: t(
              'Note: Payments are to be made as per project milestones. Any additional civil or electrical work (if required) will be charged separately.',
              size: 8.1,
              color: _slate,
              align: pw.TextAlign.center,
            ),
          ),
          pw.SizedBox(height: 18),
          greenBar('CONTACT AND NEXT STEPS', padV: 4.5),
          kvGrid([
            ['Project representative', repName],
            ['Mobile number', repPhone],
            ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
          ], col1W: 156, padV: 6.0, fontSize: 8.3),
          pw.SizedBox(height: 16),
          signatureBlock(companyH: 94, clientH: 64),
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
          ], col1W: 152, padV: 4.5, fontSize: 7.95),
          pw.SizedBox(height: 9),
          greenBar('ANNEXURE C - MODULE MOUNTING STRUCTURE (MMS)'),
          kvGrid([
            ['Structure type', 'Flat roof - regular (6x8 south-north elevated)'],
            ['Orientation and tilt angle', 'True south facing, 15 degrees (site-adapted)'],
            ['Wind speed resistance', 'Up to 150 kmph'],
            ['Lower end clearance', '100 mm standard / 6 ft south - 8 ft north (elevated)'],
            ['Material', 'Hot-dip galvanized iron (HDGI) structure'],
            ['Structural warranty', '5 years warranty'],
          ], col1W: 152, padV: 4.5, fontSize: 7.95),
          pw.SizedBox(height: 9),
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
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4.7),
                      child: t('${q.bom[idx].slNo}', size: 7.5, weight: pw.FontWeight.bold, color: _slate, align: pw.TextAlign.center),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.7),
                      child: t(q.bom[idx].component, size: 7.5, weight: pw.FontWeight.bold, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.7),
                      child: t(q.bom[idx].specification, size: 7.4, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.7),
                      child: t(q.bom[idx].make, size: 7.4, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.7),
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
    // FULL MODE PAGE 7 OF 7 — CLOSING TERMS, SITE/MAP IMAGES, CONTACT & STAMP/SIGN
    // =========================================================================
    pw.Widget siteFrame(String caption, pw.MemoryImage? img, String placeholder) => pw.Expanded(
          child: pw.Container(
            height: 204,
            decoration: pw.BoxDecoration(
              color: _zebra,
              border: pw.Border.all(color: _borderDark, width: 0.7),
            ),
            child: pw.Column(
              children: [
                pw.Expanded(
                  child: pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: img != null
                        ? pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain))
                        : pw.Center(
                            child: t(placeholder, size: 7.5, color: _grayLabel, align: pw.TextAlign.center),
                          ),
                  ),
                ),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(vertical: 5),
                  decoration: const pw.BoxDecoration(
                    color: _cellShade,
                    border: pw.Border(top: pw.BorderSide(color: _border, width: 0.6)),
                  ),
                  child: t(caption, size: 7.3, weight: pw.FontWeight.bold, color: _slate, align: pw.TextAlign.center),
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
          for (final b in _kPage7ClosingBullets) dotBullet(b, leftPad: 6, size: 8.2, bottom: 4.8, lineSpacing: 1.5),
          pw.SizedBox(height: 8),
          greenBar('SITE IMAGES - BEFORE & AFTER'),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              siteFrame('BEFORE INSTALLATION (SITE / ROOF)', siteBeforeImg, 'Select Site Photo from Gallery'),
              pw.SizedBox(width: 14),
              siteFrame('AFTER INSTALLATION (PLANT / MAP LAYOUT)', siteAfterImg, 'Select Plant Photo or Roof Map'),
            ],
          ),
          pw.SizedBox(height: 11),
          greenBar('CONTACT AND NEXT STEPS'),
          kvGrid([
            ['Project representative', repName],
            ['Mobile number', repPhone],
            ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
          ], col1W: 156, padV: 5.0, fontSize: 8.1),
          pw.SizedBox(height: 10),
          signatureBlock(companyH: 88, clientH: 58),
        ],
      ),
    );
  }

  return doc.save();
}
