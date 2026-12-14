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
const _cellShade = PdfColor.fromInt(0xFFF4F7F9);
const _coverBgMask = PdfColor.fromInt(0xFFF7F8F9);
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

/// Builds the exact 7-page Full DPR (Estimator & Give a Quotation) or exact 5-page Proposal (Quick Estimator)
/// matching the reference Gen Solar PDF layout verbatim.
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
  final totalPages = isQuick ? 4 : 7;
  final headerImg = pw.MemoryImage(header);
  final footerImg = pw.MemoryImage(footer);
  final coverMemory = (coverBg != null && coverBg.isNotEmpty) ? pw.MemoryImage(coverBg) : null;
  final stepsMemory = (stepsImg != null && stepsImg.isNotEmpty) ? pw.MemoryImage(stepsImg) : null;
  final payMemory = (paymentTermsImg != null && paymentTermsImg.isNotEmpty) ? pw.MemoryImage(paymentTermsImg) : null;

  final kwStr = kwText(q.capacityKwp);
  final customerName = p.customerName.trim().isEmpty ? 'Valued Solar Customer' : p.customerName.trim();
  final customerMobile = p.customerMobile.trim().isEmpty ? 'Not Provided' : p.customerMobile.trim();
  final siteAddress = p.sitePlace.trim().isEmpty ? 'Hyderabad' : p.sitePlace.trim();
  final projectName = p.plantTitle.trim().isNotEmpty
      ? p.plantTitle.trim().toUpperCase()
      : '${customerName.toUpperCase()} SOLAR POWER PLANT';
  final projectSize = '$kwStr KW ${p.moduleStandard.toUpperCase()} ${p.systemType.toUpperCase()} ROOFTOP SOLAR';
  final refNo = p.quoteNumber.trim().isEmpty ? 'GS-SOLAR-001' : p.quoteNumber.trim();
  final dateStr = _dateDmy(p.dateLabel);
  final validUntilStr = _validUntil();
  final roofSqft = math.max(85, (q.capacityKwp * 51).round());
  final repName = p.preparedBy.trim().isEmpty ? 'Sales Manager' : p.preparedBy.trim();
  final repPhone = p.preparedByMobile.trim().isEmpty ? '+91 95333 34645' : p.preparedByMobile.trim();

  final doc = pw.Document(
    title: '${cleanText(q.title)} - ${isQuick ? 'Gensolar Proposal' : 'Gensolar DPR'}',
    author: kCompanyName,
  );

  pw.Text t(
    String s, {
    double size = 7.7,
    pw.FontWeight? weight,
    PdfColor color = _slate,
    pw.TextAlign? align,
    double? lineSpacing,
    int? maxLines,
    pw.Font? font,
  }) =>
      pw.Text(
        cleanText(s),
        textAlign: align,
        maxLines: maxLines,
        style: pw.TextStyle(
          font: font,
          fontSize: size,
          fontWeight: weight,
          color: color,
          lineSpacing: lineSpacing,
        ),
      );

  pw.Widget greenBar(String title) => pw.Container(
        width: double.infinity,
        color: _green,
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 3.4),
        child: t(title, size: 8.1, weight: pw.FontWeight.bold, color: PdfColors.white),
      );

  pw.Widget kvGrid(List<List<String>> rows, {double col1W = 158, double padV = 3.2}) => pw.Table(
        border: pw.TableBorder.all(color: _border, width: 0.45),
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
                  padding: pw.EdgeInsets.symmetric(horizontal: 6, vertical: padV),
                  child: t(r[0], size: 7.6, weight: pw.FontWeight.bold, color: _slate),
                ),
                pw.Container(
                  color: PdfColors.white,
                  padding: pw.EdgeInsets.symmetric(horizontal: 6, vertical: padV),
                  child: t(r[1], size: 7.6, color: _slate),
                ),
              ],
            ),
        ],
      );

  pw.Widget dotBullet(String text, {double leftPad = 14, double size = 7.5, double bottom = 2.0}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: leftPad, bottom: bottom),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 3.2, right: 6),
              child: pw.Container(
                width: 2.6,
                height: 2.6,
                decoration: const pw.BoxDecoration(color: _ink, shape: pw.BoxShape.circle),
              ),
            ),
            pw.Expanded(child: t(text, size: size, color: _slate, lineSpacing: 1.2)),
          ],
        ),
      );

  pw.Widget dashBullet(String text, {double leftPad = 4, double size = 7.45, double bottom = 2.2}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: leftPad, bottom: bottom),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(width: 9, child: t('-', size: size, weight: pw.FontWeight.bold, color: _slate)),
            pw.Expanded(child: t(text, size: size, color: _slate, lineSpacing: 1.15)),
          ],
        ),
      );

  void addLetterheadPage(int pageNum, pw.Widget body) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(42, 9, 42, 0),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Center(child: pw.Image(headerImg, height: 34, fit: pw.BoxFit.contain)),
                  pw.SizedBox(height: 4),
                  pw.Align(
                    alignment: pw.Alignment.centerRight,
                    child: t('Ref: $refNo  |  Page $pageNum of $totalPages', size: 7.4, color: _grayLabel),
                  ),
                ],
              ),
            ),
            pw.Expanded(
              child: pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(42, 3, 42, 3),
                child: body,
              ),
            ),
            pw.Image(footerImg, width: PdfPageFormat.a4.width, height: 92, fit: pw.BoxFit.contain),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // PAGE 1 — EXACT REFERENCE COVER PAGE (Raju_5kW.pdf Page 1)
  // =========================================================================
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) {
        const h = 841.89;
        final coverRows = <List<String>>[
          ['PROJECT NAME', projectName],
          ['PROJECT SIZE', projectSize],
          ['CUSTOMER NAME', customerName.toUpperCase()],
          ['MOBILE NUMBER', customerMobile],
          ['ADDRESS', siteAddress],
        ];

        return pw.Stack(
          children: [
            if (coverMemory != null)
              pw.Positioned(left: 0, top: 0, right: 0, bottom: 0, child: pw.Image(coverMemory, fit: pw.BoxFit.fill))
            else
              pw.Positioned(left: 0, top: 0, right: 0, bottom: 0, child: pw.Container(color: _coverBgMask)),

            // Quick Estimator ONLY: replace baked "DPR (Detailed Project Report)" with "PROPOSAL"
            if (isQuick)
              pw.Positioned(
                left: 294,
                top: 364,
                child: pw.Container(
                  width: 286,
                  height: 132,
                  color: _coverBgMask,
                  alignment: pw.Alignment.center,
                  child: t('PROPOSAL', size: 36, weight: pw.FontWeight.bold, color: _green),
                ),
              ),

            // Write the 5 lines INSIDE the existing yellow-gold rounded box of gensolar-cover-bg.jpg
            pw.Positioned(
              left: 28,
              top: 564,
              child: pw.SizedBox(
                width: 396,
                child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  for (var idx = 0; idx < coverRows.length; idx++)
                    pw.Padding(
                      padding: pw.EdgeInsets.only(bottom: idx == 3 ? 12 : 14),
                      child: pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.SizedBox(
                            width: 106,
                            child: t(
                              coverRows[idx][0],
                              size: 9.2,
                              weight: pw.FontWeight.bold,
                              color: _ink,
                              font: pw.Font.courierBold(),
                            ),
                          ),
                          pw.SizedBox(
                            width: 12,
                            child: t(
                              ':',
                              size: 9.2,
                              weight: pw.FontWeight.bold,
                              color: _ink,
                              font: pw.Font.courierBold(),
                            ),
                          ),
                          pw.Expanded(
                            child: t(
                              coverRows[idx][1],
                              size: 9.2,
                              weight: idx == 4 ? pw.FontWeight.normal : pw.FontWeight.bold,
                              color: _ink,
                              font: idx == 4 ? pw.Font.helvetica() : pw.Font.courierBold(),
                              maxLines: 2,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              ),
            ),

            // Bottom-right DATE inside the existing dark green bottom strip
            pw.Positioned(
              right: 22,
              bottom: 24,
              child: t('DATE: $dateStr', size: 10.5, weight: pw.FontWeight.bold, color: PdfColors.white),
            ),

            if (coverMemory == null && !isQuick)
              pw.Positioned(
                left: 0,
                right: 0,
                top: h * 0.42,
                child: pw.Center(child: t('DPR', size: 36, weight: pw.FontWeight.bold, color: _green)),
              ),
          ],
        );
      },
    ),
  );

  // =========================================================================
  // PAGE 2 — EXACT REFERENCE PAGE 2 (PROPOSAL DETAILS & ABOUT GEN SOLAR)
  // =========================================================================
  pw.Widget subHead(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 5.5, bottom: 2.0),
        child: t(s, size: 8.1, weight: pw.FontWeight.bold, color: _green),
      );

  pw.Widget bodyPara(String s, {bool indent = true}) => pw.Padding(
        padding: pw.EdgeInsets.only(left: indent ? 15 : 0, bottom: 3.0),
        child: t(s, size: 7.55, color: _slate, lineSpacing: 1.25),
      );

  addLetterheadPage(
    2,
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        // Dark green title banner
        if (isQuick)
          pw.Container(
            width: double.infinity,
            color: _green,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: t('PROPOSAL', size: 13.5, weight: pw.FontWeight.bold, color: PdfColors.white),
          )
        else
          pw.Container(
            width: double.infinity,
            color: _green,
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5.5),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                t('25 YEARS OF GENESIS POWERONICS EXCELLENCE | SOLAR PV PROPOSAL',
                    size: 6.6, weight: pw.FontWeight.bold, color: _gold),
                pw.SizedBox(height: 2.5),
                t('DETAILED PROJECT REPORT', size: 13.5, weight: pw.FontWeight.bold, color: PdfColors.white),
              ],
            ),
          ),
        pw.SizedBox(height: 9),

        greenBar('PROPOSAL DETAILS'),
        kvGrid([
          ['Consumer category and phase', '${p.consumerCategory}, ${p.phaseType}'],
          ['Estimated roof footprint', '~$roofSqft sq. Ft'],
          ['Offer valid until', validUntilStr],
        ]),
        pw.SizedBox(height: 10),

        greenBar('ABOUT GEN SOLAR - GO SOLAR. GO SMART. GO GEN SOLAR.'),
        pw.SizedBox(height: 2),

        subHead('Go Solar. Go Smart. Go Gen Solar'),
        bodyPara(
          "At Gen Solar, we believe clean energy should be simple, affordable, and within everyone's reach. Our mission is to make solar power not just a choice, but the smart choice for homes and businesses everywhere. Gen Solar is powered by the strong legacy of Genesis Poweronics, a trusted name in energy solutions for over 25 years.",
        ),

        subHead('A Legacy of Power, A Vision for Change'),
        bodyPara(
          'For more than two decades, Genesis Poweronics has delivered reliable power solutions across India. Over time, the company expanded into IT, real estate, and wellness, always guided by innovation, quality, and trust. That deep expertise in energy naturally inspired the next big step: a cleaner, brighter future. This vision gave birth to Gen Solar, a Genesis Poweronics venture dedicated to making solar energy the way forward.',
        ),

        subHead('Our Solar Solutions'),
        bodyPara('We provide end-to-end solar energy systems, tailored to your needs:', indent: false),
        dotBullet('Expert consultation and system design', leftPad: 22),
        dotBullet('Quality procurement and hassle-free installation', leftPad: 22),
        dotBullet('Reliable after-sales service and long-term support', leftPad: 22),

        subHead('Every Project Is:'),
        dotBullet('Built with Tier 1 global components for maximum efficiency and durability', leftPad: 22),
        dotBullet('Managed by our in-house specialists to ensure accountability and excellence', leftPad: 22),
        dotBullet('Backed by 24x7 customer support, giving you peace of mind for years to come', leftPad: 22),

        subHead('Gen Solar The Value We Deliver'),
        bodyPara(
          'Choosing Gen Solar is not just about going green. It is also about creating a long-term financial asset. With our systems, you can:',
          indent: false,
        ),
        dotBullet('Earn over 30% ROI annually', leftPad: 22),
        dotBullet('Break even in just 3 to 4 years', leftPad: 22),
        dotBullet('Keep saving for decades ahead', leftPad: 22),
        bodyPara('And with our flexible financing and zero-cost EMI options, solar becomes affordable from day one.', indent: false),

        subHead('Gen Solar Smart Technology, Better Service'),
        bodyPara(
          'Our solar systems come with intelligent monitoring tools so you can track your energy generation, usage, and savings in real time. With the upcoming Gen Solar mobile app, you will have full control of your system anytime, anywhere. We are also backed by a pan-India service network, with issues typically resolved within 24 to 48 hours, because your peace of mind matters to us.',
        ),

        subHead('Our Mission'),
        bodyPara(
          "To accelerate India's clean energy transition by delivering reliable, transparent, high-efficiency solar power systems backed by engineering integrity and lifetime support.",
        ),

        subHead('Our Vision'),
        bodyPara(
          'To empower every Indian home, business and institution with energy independence through world-class solar technology, honest pricing and trusted 25-year performance.',
        ),
      ],
    ),
  );

  // =========================================================================
  // PAGE 3 — FULL MODE: STEPS + PRICE SCHEDULE + NOTES + TERMS + BANK + ANNEX A
  //          QUICK MODE: ONLY COMMERCIAL PRICE SCHEDULE & ITS TABLE
  // =========================================================================
  final priceRows = <List<Object>>[
    ['System Size', '$kwStr KW', false, false],
    ['Basic system price (supply, installation and commissioning)', inr(q.basicCost), false, false],
    ['Composite GST (${p.gstPercent.toStringAsFixed(1)}%)', '+ ${inr(q.gstAmount)}', false, false],
    ['Total contract value (inclusive of GST)', inr(q.grossCost), true, false],
    [
      'Less: PM Surya Ghar central subsidy (direct DBT to customer)',
      q.subsidy > 0 ? '- ${inr(q.subsidy)}' : 'Rs. 0 (Not Applicable)',
      false,
      false,
    ],
    ['EFFECTIVE NET CUSTOMER INVESTMENT', inr(q.netPayable), true, true],
  ];

  final priceTable = pw.Center(
    child: pw.SizedBox(
      width: 364,
      child: pw.Table(
        border: pw.TableBorder.all(color: _border, width: 0.45),
        columnWidths: const {
          0: pw.FixedColumnWidth(260),
          1: pw.FixedColumnWidth(104),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: _green),
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3.8),
                child: t('Description', size: 7.8, weight: pw.FontWeight.bold, color: PdfColors.white),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3.8),
                child: t('Amount (INR)', size: 7.8, weight: pw.FontWeight.bold, color: PdfColors.white, align: pw.TextAlign.right),
              ),
            ],
          ),
          for (final r in priceRows)
            pw.TableRow(
              decoration: pw.BoxDecoration(color: (r[3] as bool) ? _green : PdfColors.white),
              children: [
                pw.Padding(
                  padding: pw.EdgeInsets.symmetric(horizontal: 6, vertical: (r[3] as bool) ? 4.0 : 3.3),
                  child: t(
                    r[0] as String,
                    size: 7.55,
                    weight: (r[2] as bool) ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: (r[3] as bool) ? PdfColors.white : _ink,
                  ),
                ),
                pw.Padding(
                  padding: pw.EdgeInsets.symmetric(horizontal: 6, vertical: (r[3] as bool) ? 4.0 : 3.3),
                  child: t(
                    r[1] as String,
                    size: 7.55,
                    weight: (r[2] as bool) ? pw.FontWeight.bold : pw.FontWeight.normal,
                    color: (r[3] as bool) ? PdfColors.white : _ink,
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
        if (!isQuick) ...[
          t('STEPS TO GO SOLAR', size: 8.1, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 5),
          if (stepsMemory != null) ...[
            pw.Center(child: pw.Image(stepsMemory, width: 511, height: 112, fit: pw.BoxFit.contain)),
            pw.SizedBox(height: 8),
          ],
        ],
        greenBar('COMMERCIAL PRICE SCHEDULE (INR)'),
        pw.SizedBox(height: 6),
        priceTable,
        if (isQuick) ...[
          pw.SizedBox(height: 9),
          greenBar('SCOPE OF WORK'),
          pw.SizedBox(height: 5),
          t('A. Handled by Gen Solar (Turnkey EPC)', size: 8.0, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3),
          for (final b in _kScopeGenSolar) dashBullet(b, size: 7.35, bottom: 2.0),
          pw.SizedBox(height: 4),
          t('B. Handled by Client', size: 8.0, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3),
          for (final b in _kScopeClient) dashBullet(b, size: 7.35, bottom: 2.0),
        ],
        if (!isQuick) ...[
          pw.SizedBox(height: 9),
          t('Important Pricing and PM Surya Ghar Subsidy Notes', size: 7.7, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3.5),
          dashBullet(
            'PM Surya Ghar subsidy (residential DCR): Rs. 30,000 (1 kW), Rs. 60,000 (2 kW), Rs. 78,000 fixed (3 kW and above); RWA society: Rs. 18,000 per kW.',
            size: 7.35,
          ),
          dashBullet(
            'The subsidy is credited directly to the customer bank account by DBT after the DISCOM commissioning inspection.',
            size: 7.35,
          ),
          pw.SizedBox(height: 7),
          greenBar('TERMS & CONDITIONS'),
          pw.SizedBox(height: 5),
          for (final b in _kPage3TermsBullets) dotBullet(b, leftPad: 16, size: 7.35, bottom: 2.5),
          pw.SizedBox(height: 3),
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 4),
            child: t(_kPage3BankLine, size: 7.25, weight: pw.FontWeight.bold, color: _ink, lineSpacing: 1.25),
          ),
          pw.SizedBox(height: 9),
          greenBar('ANNEXURE A - SOLAR PV MODULES'),
          kvGrid([
            ['Manufacturer / make', 'WAAREE'],
            ['Rated WP', '${p.panelWp} Wp ${p.moduleStandard} bifacial'],
            ['Quantity', '${p.panelCount}'],
            ['Product warranty', '12 years manufacturer warranty'],
            ['Performance warranty', '30 years linear output (<=2% in year 1, <0.45% per year thereafter)'],
          ], col1W: 152, padV: 3.0),
        ],
      ],
    ),
  );

  // =========================================================================
  // PAGE 4 & PAGE 5 — FULL 7-PAGE DPR ONLY (SKIPPED IN QUICK ESTIMATOR)
  // =========================================================================
  if (!isQuick) {
    // PAGE 4 OF 7 — ANNEXURE B, ANNEXURE C & 14-ITEM BOM
    addLetterheadPage(
      4,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('ANNEXURE B - SOLAR INVERTER DETAILS'),
          kvGrid([
            ['Manufacturer / make', 'Polycab'],
            ['Quantity', '1 unit'],
            ['AC capacity rating', '$kwStr kW (${p.systemType})'],
            ['Phase', p.phaseType],
            ['Monitoring', 'Wi-Fi cloud monitoring app'],
            ['Warranty', '8 years standard manufacturer warranty'],
          ], col1W: 152, padV: 3.2),
          pw.SizedBox(height: 5),

          greenBar('ANNEXURE C - MODULE MOUNTING STRUCTURE (MMS)'),
          kvGrid([
            ['Structure type', 'Flat roof - regular (6x8 south-north elevated)'],
            ['Orientation and tilt angle', 'True south facing, 15 degrees (site-adapted)'],
            ['Wind speed resistance', 'Up to 150 kmph'],
            ['Lower end clearance', '100 mm standard / 6 ft south - 8 ft north (elevated)'],
            ['Material', 'Hot-dip galvanized iron (HDGI) structure'],
            ['Structural warranty', '5 years warranty'],
          ], col1W: 152, padV: 3.2),
          pw.SizedBox(height: 5),

          greenBar('BILL OF MATERIALS (BOM) - BALANCE OF SYSTEM'),
          pw.SizedBox(height: 5),
          t('The modules, the inverter and the mounting structure are described in Annexures A, B and C.', size: 7.45, color: _muted),
          pw.SizedBox(height: 5),

          pw.Table(
            border: pw.TableBorder.all(color: _border, width: 0.45),
            columnWidths: const {
              0: pw.FixedColumnWidth(30),
              1: pw.FixedColumnWidth(92),
              2: pw.FlexColumnWidth(),
              3: pw.FixedColumnWidth(62),
              4: pw.FixedColumnWidth(96),
            },
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: _green),
                children: [
                  for (final h in const ['S.No', 'Component', 'Specification', 'Make', 'Qty'])
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4.5, vertical: 3.5),
                      child: t(h, size: 7.35, weight: pw.FontWeight.bold, color: PdfColors.white),
                    ),
                ],
              ),
              for (final b in q.bom)
                pw.TableRow(
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4.5, vertical: 2.8),
                      child: t('${b.slNo}', size: 7.2, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4.5, vertical: 2.8),
                      child: t(b.component, size: 7.2, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4.5, vertical: 2.8),
                      child: t(b.specification, size: 7.2, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4.5, vertical: 2.8),
                      child: t(b.make, size: 7.2, color: _slate),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 4.5, vertical: 2.8),
                      child: t(b.qty, size: 7.2, color: _slate),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );

    // PAGE 5 OF 7 — EXACT Raju_5 one kW.pdf (ESTIMATED ENERGY GENERATION + CHARTS + PAYMENT TERMS)
    pw.Widget legendSwatch(PdfColor c, String label) => pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Container(width: 7.5, height: 7.5, color: c),
            pw.SizedBox(width: 4),
            t(label, size: 7.1, color: _muted),
          ],
        );

    pw.Widget monthlyChart() {
      final rawMax = q.monthly.fold<double>(250, (a, m) => math.max(a, math.max(m.usageKwh, m.solarKwh)));
      final step = ((rawMax / 4 / 50).ceil() * 50).clamp(50, 1000000).toDouble();
      final ceilMax = step * 4;
      const chartH = 118.0;

      return pw.Container(
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _border, width: 0.6)),
        padding: const pw.EdgeInsets.fromLTRB(6, 8, 8, 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.SizedBox(
              width: 30,
              height: chartH + 14,
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i <= 4; i++)
                    t(groupIndian((ceilMax * (1 - i / 4)).round()), size: 6.4, color: _grayLabel),
                  pw.SizedBox(height: 10),
                ],
              ),
            ),
            pw.SizedBox(width: 5),
            pw.Expanded(
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  for (final m in q.monthly)
                    pw.Expanded(
                      child: pw.Column(
                        mainAxisAlignment: pw.MainAxisAlignment.end,
                        children: [
                          pw.SizedBox(
                            height: chartH,
                            child: pw.Row(
                              mainAxisAlignment: pw.MainAxisAlignment.center,
                              crossAxisAlignment: pw.CrossAxisAlignment.end,
                              children: [
                                pw.Container(
                                  width: 10,
                                  height: (m.usageKwh / ceilMax * chartH).clamp(2.0, chartH),
                                  color: _barGrey,
                                ),
                                pw.SizedBox(width: 2),
                                pw.Container(
                                  width: 10,
                                  height: (m.solarKwh / ceilMax * chartH).clamp(2.0, chartH),
                                  color: _barGreen,
                                ),
                              ],
                            ),
                          ),
                          pw.SizedBox(height: 3),
                          t(m.label, size: 6.4, color: _muted),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    pw.Widget yearlyChart() {
      final rawMax = q.yearly.fold<double>(1000, (a, y) => math.max(a, math.max(y.solarKwh, y.usageKwh)));
      final step = ((rawMax / 4 / 500).ceil() * 500).clamp(500, 10000000).toDouble();
      final ceilMax = step * 4;
      const chartH = 118.0;

      return pw.Container(
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _border, width: 0.6)),
        padding: const pw.EdgeInsets.fromLTRB(6, 8, 8, 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.SizedBox(
              width: 34,
              height: chartH + 14,
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i <= 4; i++)
                    t(groupIndian((ceilMax * (1 - i / 4)).round()), size: 6.4, color: _grayLabel),
                  pw.SizedBox(height: 10),
                ],
              ),
            ),
            pw.SizedBox(width: 5),
            pw.Expanded(
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  for (final y in q.yearly)
                    pw.Expanded(
                      child: pw.Column(
                        mainAxisAlignment: pw.MainAxisAlignment.end,
                        children: [
                          pw.SizedBox(
                            height: chartH,
                            child: pw.Row(
                              mainAxisAlignment: pw.MainAxisAlignment.center,
                              crossAxisAlignment: pw.CrossAxisAlignment.end,
                              children: [
                                pw.Container(
                                  width: 5.2,
                                  height: (y.solarKwh / ceilMax * chartH).clamp(2.0, chartH),
                                  color: _barBlue,
                                ),
                                pw.SizedBox(width: 1.2),
                                pw.Container(
                                  width: 5.2,
                                  height: (y.usageKwh / ceilMax * chartH).clamp(2.0, chartH),
                                  color: _barAmber,
                                ),
                              ],
                            ),
                          ),
                          pw.SizedBox(height: 3),
                          t(
                            (y.year == 1 || y.year % 5 == 0 || y.year == 25) ? 'Y${y.year}' : '',
                            size: 6.2,
                            color: _muted,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    addLetterheadPage(
      5,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          t('Estimated Energy Generation', size: 9.4, color: _green),
          pw.SizedBox(height: 5),
          t('Key Energy Generation Estimates', size: 8.6, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 3),
          t('The provided text gives the following estimates based on a generation factor:', size: 7.9, color: _slate),
          pw.SizedBox(height: 3),
          dotBullet('Average Daily Generation per KW: ~4 units (kWh)  (Plant Avg: ${fmt1(q.dailyGen)} kWh/day)', leftPad: 20, size: 7.8),
          dotBullet('Average Monthly Generation per KW: ~120 units (kWh)  (Plant Avg: ${groupIndian(q.monthlyGen)} kWh/mo)', leftPad: 20, size: 7.8),
          pw.SizedBox(height: 8),

          t('Month-wise electricity usage vs. estimated solar generation (kWh)', size: 8.2, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 3),
          pw.Row(children: [
            legendSwatch(_barGrey, 'Grid usage (kWh)'),
            pw.SizedBox(width: 16),
            legendSwatch(_barGreen, 'Solar generation (kWh)'),
          ]),
          pw.SizedBox(height: 4),
          monthlyChart(),
          pw.SizedBox(height: 10),

          t('Year-wise solar generation vs. annual grid usage (years 1-25)', size: 8.2, weight: pw.FontWeight.bold, color: _ink),
          pw.SizedBox(height: 3),
          pw.Row(children: [
            legendSwatch(_barBlue, 'Solar generation (kWh)'),
            pw.SizedBox(width: 16),
            legendSwatch(_barAmber, 'Annual grid usage (kWh)'),
          ]),
          pw.SizedBox(height: 4),
          yearlyChart(),
          pw.SizedBox(height: 11),

          greenBar('PAYMENT TERMS AND PROJECT EXECUTION TIMELINE'),
          pw.SizedBox(height: 6),
          if (payMemory != null) ...[
            pw.Center(child: pw.Image(payMemory, width: 495, height: 74, fit: pw.BoxFit.contain)),
            pw.SizedBox(height: 5),
          ],
          pw.Center(
            child: t(
              'Note: Payments are to be made as per project milestones. Any additional civil or electrical work (if required) will be charged separately.',
              size: 7.5,
              color: _slate,
              align: pw.TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  if (isQuick) {
    // =========================================================================
    // PAGE 4 OF 4 (QUICK MODE) — TERMS & CONDITIONS + CLOSING + CONTACT & SIGN-OFF
    // =========================================================================
    addLetterheadPage(
      4,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('TERMS & CONDITIONS'),
          pw.SizedBox(height: 4),
          t('Warranty Details', size: 7.8, color: _green),
          pw.SizedBox(height: 2.5),
          t('Solar PV Modules:', size: 7.7, color: _ink),
          pw.SizedBox(height: 2.5),
          for (final b in _kPage6ModuleSubs) dotBullet(b, leftPad: 20, size: 7.4, bottom: 1.8),
          pw.SizedBox(height: 2),
          for (final b in _kPage6TermsBullets) dotBullet(b, leftPad: 6, size: 7.4, bottom: 1.9),
          pw.SizedBox(height: 2),
          for (final b in _kPage7ClosingBullets) dotBullet(b, leftPad: 6, size: 7.45, bottom: 2.4),
          pw.SizedBox(height: 7),
          greenBar('CONTACT AND NEXT STEPS'),
          kvGrid([
            ['Project representative', repName],
            ['Mobile number', repPhone],
            ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
          ], col1W: 152, padV: 4.0),
          pw.SizedBox(height: 6),
          pw.Table(
            border: pw.TableBorder.all(color: _border, width: 0.45),
            columnWidths: const {
              0: pw.FixedColumnWidth(152),
              1: pw.FlexColumnWidth(),
            },
            children: [
              for (final r in const [
                ['For GENESIS POWERONICS INDIA PVT. LTD.', 'Authorized signatory - signature and stamp'],
                ['Client acceptance and approval', 'Signature and date: ______________________'],
              ])
                pw.TableRow(
                  children: [
                    pw.Container(
                      height: 40,
                      color: _cellShade,
                      alignment: pw.Alignment.centerLeft,
                      padding: const pw.EdgeInsets.symmetric(horizontal: 6),
                      child: t(r[0], size: 7.7, weight: pw.FontWeight.bold, color: _ink),
                    ),
                    pw.Container(
                      height: 40,
                      color: PdfColors.white,
                      alignment: pw.Alignment.centerLeft,
                      padding: const pw.EdgeInsets.symmetric(horizontal: 6),
                      child: t(r[1], size: 7.7, color: _slate),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  } else {
    // =========================================================================
    // PAGE 6 OF 7 (FULL MODE) — SCOPE OF WORK & TERMS
    // =========================================================================
    addLetterheadPage(
      6,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          greenBar('SCOPE OF WORK'),
          pw.SizedBox(height: 6),
          t('A. Handled by Gen Solar (Turnkey EPC)', size: 8.0, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3.5),
          for (final b in _kScopeGenSolar) dashBullet(b, size: 7.35, bottom: 2.2),

          pw.SizedBox(height: 5),
          t('B. Handled by Client', size: 8.0, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3.5),
          for (final b in _kScopeClient) dashBullet(b, size: 7.35, bottom: 2.2),

          pw.SizedBox(height: 8),
          t('TERMS & CONDITIONS', size: 8.2, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 3),
          t('Warranty Details', size: 7.8, color: _green),
          pw.SizedBox(height: 3),
          t('Solar PV Modules:', size: 7.7, color: _ink),
          pw.SizedBox(height: 2.5),
          for (final b in _kPage6ModuleSubs) dotBullet(b, leftPad: 20, size: 7.4, bottom: 1.8),
          pw.SizedBox(height: 2),
          for (final b in _kPage6TermsBullets) dotBullet(b, leftPad: 6, size: 7.4, bottom: 2.0),
        ],
      ),
    );

    // =========================================================================
    // PAGE 7 OF 7 (FULL MODE) — CLOSING TERMS, SITE IMAGES, CONTACT & SIGN-OFF
    // =========================================================================
    addLetterheadPage(
      7,
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (final b in _kPage7ClosingBullets) dotBullet(b, leftPad: 6, size: 7.85, bottom: 4.5),
          pw.SizedBox(height: 10),
          t('SITE IMAGES - BEFORE & AFTER', size: 8.2, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              pw.Expanded(
                child: pw.Container(
                  height: 150,
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: _border, width: 0.6)),
                  alignment: pw.Alignment.bottomCenter,
                  padding: const pw.EdgeInsets.only(bottom: 6),
                  child: t('BEFORE INSTALLATION', size: 7.3, weight: pw.FontWeight.bold, color: _grayLabel),
                ),
              ),
              pw.SizedBox(width: 14),
              pw.Expanded(
                child: pw.Container(
                  height: 150,
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: _border, width: 0.6)),
                  alignment: pw.Alignment.bottomCenter,
                  padding: const pw.EdgeInsets.only(bottom: 6),
                  child: t('AFTER INSTALLATION', size: 7.3, weight: pw.FontWeight.bold, color: _grayLabel),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 7),
          greenBar('CONTACT AND NEXT STEPS'),
          kvGrid([
            ['Project representative', repName],
            ['Mobile number', repPhone],
            ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
          ], col1W: 152, padV: 4.5),
          pw.SizedBox(height: 6),
          pw.Table(
            border: pw.TableBorder.all(color: _border, width: 0.45),
            columnWidths: const {
              0: pw.FixedColumnWidth(152),
              1: pw.FlexColumnWidth(),
            },
            children: [
              for (final r in const [
                ['For GENESIS POWERONICS INDIA PVT. LTD.', 'Authorized signatory - signature and stamp'],
                ['Client acceptance and approval', 'Signature and date: ______________________'],
              ])
                pw.TableRow(
                  children: [
                    pw.Container(
                      height: 44,
                      color: _cellShade,
                      alignment: pw.Alignment.centerLeft,
                      padding: const pw.EdgeInsets.symmetric(horizontal: 6),
                      child: t(r[0], size: 7.7, weight: pw.FontWeight.bold, color: _ink),
                    ),
                    pw.Container(
                      height: 44,
                      color: PdfColors.white,
                      alignment: pw.Alignment.centerLeft,
                      padding: const pw.EdgeInsets.symmetric(horizontal: 6),
                      child: t(r[1], size: 7.7, color: _slate),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  return doc.save();
}
