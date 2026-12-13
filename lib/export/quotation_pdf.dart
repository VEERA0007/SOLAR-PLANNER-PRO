import 'dart:math' as math;
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../core/calc.dart';
import '../core/quotation.dart';
import 'text_clean.dart';

const String kCompanyName = 'Genesis Poweronics India Private Limited (Gensolar)';

const _navy = PdfColor.fromInt(0xFF0F2942);
const _navyDark = PdfColor.fromInt(0xFF081B2E);
const _green = PdfColor.fromInt(0xFF047857);
const _amber = PdfColor.fromInt(0xFFD97706);
const _orange = PdfColor.fromInt(0xFFE65100);
const _slate = PdfColor.fromInt(0xFF334155);
const _muted = PdfColor.fromInt(0xFF64748B);
const _light = PdfColor.fromInt(0xFFF8FAFC);
const _tintGreen = PdfColor.fromInt(0xFFECFDF5);
const _tintAmber = PdfColor.fromInt(0xFFFFFBEB);
const _border = PdfColor.fromInt(0xFFCBD5E1);

/// Builds the 7-page Gen Solar QUOTATION PDF on the official Gensolar letterhead.
Future<Uint8List> buildQuotationPdf(
  Quotation q, {
  required Uint8List header,
  required Uint8List footer,
  Uint8List? coverBg,
  Uint8List? stepsImg,
  Uint8List? paymentTermsImg,
}) async {
  final p = q.i;
  final headerImg = pw.MemoryImage(header);
  final footerImg = pw.MemoryImage(footer);
  final coverMemory = (coverBg != null && coverBg.isNotEmpty) ? pw.MemoryImage(coverBg) : null;
  final stepsMemory = (stepsImg != null && stepsImg.isNotEmpty) ? pw.MemoryImage(stepsImg) : null;
  final payMemory = (paymentTermsImg != null && paymentTermsImg.isNotEmpty) ? pw.MemoryImage(paymentTermsImg) : null;

  final doc = pw.Document(
    title: '${cleanText(q.title)} - Gensolar Quotation',
    author: 'Genesis Poweronics India Private Limited (Gensolar)',
  );

  pw.Text t(
    String s, {
    double size = 8.8,
    pw.FontWeight? weight,
    PdfColor color = _slate,
    pw.TextAlign? align,
    double? height,
  }) =>
      pw.Text(
        cleanText(s),
        textAlign: align,
        style: pw.TextStyle(fontSize: size, fontWeight: weight, color: color, lineSpacing: height),
      );

  pw.Widget heading(String s, {PdfColor bg = _navy}) => pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: pw.BoxDecoration(color: bg, borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4))),
        child: pw.Text(cleanText(s), style: pw.TextStyle(color: PdfColors.white, fontSize: 9.6, fontWeight: pw.FontWeight.bold)),
      );

  pw.Widget kv(String k, String v, {bool bold = false, PdfColor? color, PdfColor? bg}) => pw.Container(
        color: bg,
        padding: const pw.EdgeInsets.symmetric(vertical: 3.2, horizontal: 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(flex: 5, child: t(k, size: 8.6, weight: bold ? pw.FontWeight.bold : null)),
            pw.SizedBox(width: 8),
            pw.Expanded(
              flex: 5,
              child: t(v, size: 8.8, color: color ?? _navy, weight: bold ? pw.FontWeight.bold : null, align: pw.TextAlign.right),
            ),
          ],
        ),
      );

  pw.Widget table(
    List<String> headers,
    List<List<String>> rows, {
    PdfColor head = _navy,
    double size = 7.8,
    Map<int, pw.TableColumnWidth>? widths,
    double cellPadV = 3.2,
    double cellPadH = 4.5,
  }) =>
      pw.TableHelper.fromTextArray(
        headerStyle: pw.TextStyle(color: PdfColors.white, fontSize: size, fontWeight: pw.FontWeight.bold),
        headerDecoration: pw.BoxDecoration(color: head),
        cellStyle: pw.TextStyle(fontSize: size, color: _slate),
        cellPadding: pw.EdgeInsets.symmetric(horizontal: cellPadH, vertical: cellPadV),
        headerPadding: pw.EdgeInsets.symmetric(horizontal: cellPadH, vertical: cellPadV + 0.8),
        rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _border, width: 0.4))),
        oddRowDecoration: const pw.BoxDecoration(color: _light, border: pw.Border(bottom: pw.BorderSide(color: _border, width: 0.4))),
        border: pw.TableBorder.all(color: _border, width: 0.5),
        columnWidths: widths,
        headers: headers.map(cleanText).toList(),
        data: rows.map((r) => r.map(cleanText).toList()).toList(),
      );

  pw.Widget bullet(String text, {double size = 8.4}) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3.5),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Container(
            width: 4,
            height: 4,
            margin: const pw.EdgeInsets.only(top: 3.5, right: 6),
            decoration: const pw.BoxDecoration(color: _green, shape: pw.BoxShape.circle),
          ),
          pw.Expanded(child: t(text, size: size, height: 1.5)),
        ]),
      );

  pw.Widget statTile(String label, String value, {PdfColor accent = _navy, PdfColor bg = _light}) => pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: pw.BoxDecoration(
            color: bg,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
            border: pw.Border.all(color: _border, width: 0.6),
          ),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            t(label, size: 7.4, color: _muted),
            pw.SizedBox(height: 2),
            t(value, size: 10.5, weight: pw.FontWeight.bold, color: accent),
          ]),
        ),
      );

  void addLetterheadPage(int pageNo, List<pw.Widget> body) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Image(headerImg, width: PdfPageFormat.a4.width, fit: pw.BoxFit.fitWidth),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 28, vertical: 4),
              decoration: const pw.BoxDecoration(
                color: _light,
                border: pw.Border(bottom: pw.BorderSide(color: _border, width: 0.6)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Expanded(child: t(q.headline, size: 8.2, weight: pw.FontWeight.bold, color: _navy)),
                  t('Ref: ${p.quoteNumber.isEmpty ? 'GEN-SOLAR' : p.quoteNumber}  |  Page $pageNo of 7', size: 7.8, color: _muted),
                ],
              ),
            ),
            pw.Expanded(
              child: pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(28, 10, 28, 8),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: body),
              ),
            ),
            pw.Image(footerImg, width: PdfPageFormat.a4.width, fit: pw.BoxFit.fitWidth),
          ],
        ),
      ),
    );
  }

  final contactPhone = p.preparedByMobile.isNotEmpty ? p.preparedByMobile : '+91 95333 34645';
  final preparedByLine = p.preparedBy.isEmpty
      ? 'Gen Solar EPC Team'
      : (p.preparedByRole.isEmpty ? p.preparedBy : '${p.preparedBy} (${p.preparedByRole})');

  // =========================================================================
  // PAGE 1: COVER PAGE (QUOTATION)
  // =========================================================================
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (ctx) => pw.Stack(
        fit: pw.StackFit.expand,
        children: [
          if (coverMemory != null)
            pw.Image(coverMemory, fit: pw.BoxFit.cover)
          else
            pw.Container(color: _navyDark),
          // Mask any legacy "DPR" label on the cover background and show crisp QUOTATION badge
          pw.Positioned(
            top: 42,
            left: 34,
            right: 34,
            child: pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: pw.BoxDecoration(
                color: _navyDark,
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
                border: pw.Border.all(color: _amber, width: 1.5),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(
                      'QUOTATION',
                      style: pw.TextStyle(color: _amber, fontSize: 24, fontWeight: pw.FontWeight.bold, letterSpacing: 2.2),
                    ),
                    pw.SizedBox(height: 3),
                    t('Techno-Commercial Rooftop Solar Proposal', size: 10.5, color: PdfColors.white),
                  ]),
                  pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                    t('Ref: ${p.quoteNumber.isEmpty ? 'GS-QUOTE' : p.quoteNumber}', size: 9.5, weight: pw.FontWeight.bold, color: PdfColors.white),
                    pw.SizedBox(height: 2),
                    t('Date: ${p.dateLabel}', size: 8.8, color: _border),
                  ]),
                ],
              ),
            ),
          ),
          // Bottom translucent proposal summary panel
          pw.Positioned(
            left: 34,
            right: 34,
            bottom: 36,
            child: pw.Container(
              padding: const pw.EdgeInsets.all(18),
              decoration: pw.BoxDecoration(
                color: _navyDark,
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
                border: pw.Border.all(color: _amber, width: 1.2),
              ),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                t(q.title, size: 16, weight: pw.FontWeight.bold, color: PdfColors.white),
                pw.SizedBox(height: 6),
                pw.Divider(color: _amber, thickness: 1),
                pw.SizedBox(height: 6),
                pw.Row(children: [
                  pw.Expanded(
                    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                      t('PREPARED FOR', size: 7.8, weight: pw.FontWeight.bold, color: _amber),
                      pw.SizedBox(height: 3),
                      t(p.customerName.isEmpty ? 'Valued Customer' : p.customerName, size: 11.5, weight: pw.FontWeight.bold, color: PdfColors.white),
                      if (p.sitePlace.isNotEmpty) t(p.sitePlace, size: 9.2, color: _border),
                      if (p.customerMobile.isNotEmpty) t('Mobile: ${p.customerMobile}', size: 8.8, color: _border),
                      if (p.usc.isNotEmpty) t('USC / Service No: ${p.usc}', size: 8.5, color: _border),
                    ]),
                  ),
                  pw.SizedBox(width: 14),
                  pw.Expanded(
                    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                      t('SYSTEM SNAPSHOT', size: 7.8, weight: pw.FontWeight.bold, color: _amber),
                      pw.SizedBox(height: 3),
                      t('${q.capacityKwp.toStringAsFixed(2)} kWp  |  ${p.systemType} (${p.moduleStandard})', size: 10.2, weight: pw.FontWeight.bold, color: PdfColors.white),
                      t('${p.panelCount} x ${p.panelWp} Wp High-Efficiency Modules', size: 8.8, color: _border),
                      t('Net Payable: ${inr(q.netPayable)}', size: 10.5, weight: pw.FontWeight.bold, color: _amber),
                      t('Est. Generation: ${groupIndian(q.annualGen)} kWh / Year', size: 8.8, color: _border),
                    ]),
                  ),
                ]),
                pw.SizedBox(height: 10),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: pw.BoxDecoration(
                    color: _navy,
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
                  ),
                  child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                    t(kCompanyName, size: 8.2, weight: pw.FontWeight.bold, color: PdfColors.white),
                    t('Contact: $contactPhone', size: 8.2, weight: pw.FontWeight.bold, color: _amber),
                  ]),
                ),
              ]),
            ),
          ),
        ],
      ),
    ),
  );

  // =========================================================================
  // PAGE 2: ABOUT GENSOLAR + PROJECT & COMMERCIAL SUMMARY
  // =========================================================================
  addLetterheadPage(2, [
    heading('1. ABOUT GENESIS POWERONICS INDIA PRIVATE LIMITED (GENSOLAR)'),
    pw.SizedBox(height: 6),
    t(
      'Genesis Poweronics India Private Limited (Gensolar) is a premier MNRE-aligned solar EPC company specializing in high-yield rooftop and ground-mounted solar power plants across Residential, Commercial, and Industrial segments. With end-to-end engineering, ALMM-approved Tier-1 components, seamless DISCOM net-metering liaison, and PM Surya Ghar Muft Bijli Yojana subsidy support, we deliver reliable 25-year clean energy performance.',
      size: 8.5,
      height: 1.8,
    ),
    pw.SizedBox(height: 10),
    heading('2. SYSTEM SPECIFICATION & COMMERCIAL OFFER'),
    pw.SizedBox(height: 6),
    pw.Row(children: [
      statTile('System Capacity', '${q.capacityKwp.toStringAsFixed(2)} kWp', accent: _navy),
      pw.SizedBox(width: 6),
      statTile('Annual Generation', '${groupIndian(q.annualGen)} kWh', accent: _green, bg: _tintGreen),
      pw.SizedBox(width: 6),
      statTile('Year-1 Savings', inr(q.annualSavings), accent: _orange, bg: _tintAmber),
      pw.SizedBox(width: 6),
      statTile('Payback Period', q.payback == null ? '-' : '${fmt1(q.payback!)} Years', accent: _navy),
    ]),
    pw.SizedBox(height: 8),
    pw.Container(
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _border, width: 0.7),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
      ),
      child: pw.Column(children: [
        kv('Customer Name', p.customerName.isEmpty ? '-' : p.customerName, bg: _light),
        kv('Site Location', p.sitePlace.isEmpty ? '-' : p.sitePlace),
        kv('Customer Mobile', p.customerMobile.isEmpty ? '-' : p.customerMobile, bg: _light),
        kv('Consumer Category & Phase', '${p.consumerCategory}  |  ${p.phaseType}  |  ${p.systemType}'),
        kv('Solar Module Configuration', '${p.panelCount} Nos x ${p.panelWp} Wp (${p.moduleStandard} ALMM Listed)', bg: _light),
        kv('Estimated Daily / Monthly Generation', '${q.dailyGen.toStringAsFixed(1)} kWh/day  |  ${groupIndian(q.monthlyGen)} kWh/month'),
        pw.Divider(color: _border, height: 1),
        kv('Basic Project Cost (${inr(p.ratePerKw)} / kW)', inr(q.basicCost), bg: _light),
        kv('GST (${p.gstPercent.toStringAsFixed(1)}%)', inr(q.gstAmount)),
        kv('Total Gross Project Cost (Incl. GST)', inr(q.grossCost), bold: true, bg: _light),
        kv(
          'PM Surya Ghar Central Subsidy',
          q.subsidy > 0 ? '- ${inr(q.subsidy)} (Direct to Customer Bank A/c)' : 'Not Applicable (${p.consumerCategory} / ${p.moduleStandard})',
          color: q.subsidy > 0 ? _green : _muted,
        ),
        kv('Effective Net Payable Cost', inr(q.netPayable), bold: true, color: _orange, bg: _tintAmber),
      ]),
    ),
    pw.SizedBox(height: 10),
    heading('3. 25-YEAR FINANCIAL & ENVIRONMENTAL IMPACT', bg: _green),
    pw.SizedBox(height: 6),
    pw.Row(children: [
      statTile('25-Year Gross Savings', inr(q.est.lifetimeSaving), accent: _green, bg: _tintGreen),
      pw.SizedBox(width: 6),
      statTile('25-Year Net Profit', inr(q.est.lifetimeProfit), accent: _navy, bg: _light),
      pw.SizedBox(width: 6),
      statTile('CO2 Offset (25 Yrs)', '${q.est.co2Tonnes.toStringAsFixed(1)} Tonnes', accent: _green, bg: _tintGreen),
      pw.SizedBox(width: 6),
      statTile('Trees Equivalent', '${(q.est.co2Tonnes * 45).round()} Trees', accent: _amber, bg: _tintAmber),
    ]),
  ]);

  // =========================================================================
  // PAGE 3: BILL OF MATERIALS (BOM) & WARRANTIES
  // =========================================================================
  addLetterheadPage(3, [
    heading('4. BILL OF MATERIALS (BOM) & TECHNICAL SPECIFICATIONS'),
    pw.SizedBox(height: 6),
    table(
      ['S.No', 'Component', 'Technical Specification', 'Make / Brand', 'Qty'],
      [
        for (final item in q.bom)
          ['${item.slNo}', item.component, item.specification, item.make, item.qty],
      ],
      size: 7.4,
      cellPadV: 2.8,
      cellPadH: 4,
      widths: const {
        0: pw.FlexColumnWidth(0.7),
        1: pw.FlexColumnWidth(2.4),
        2: pw.FlexColumnWidth(4.0),
        3: pw.FlexColumnWidth(2.0),
        4: pw.FlexColumnWidth(1.1),
      },
    ),
    pw.SizedBox(height: 10),
    heading('5. WARRANTIES & PERFORMANCE ASSURANCE', bg: _green),
    pw.SizedBox(height: 6),
    pw.Container(
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(
        color: _tintGreen,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        border: pw.Border.all(color: _green, width: 0.6),
      ),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        bullet('Solar PV Modules: 12 years product warranty & 25 to 30 years linear power output warranty as per OEM norms.'),
        bullet('Grid-Tie Solar Inverter: 5 to 10 years standard OEM warranty (extendable as per manufacturer policy).'),
        bullet('Mounting Structure & Workmanship: 5 years installation workmanship warranty against structural or wiring defects.'),
        bullet('Free Remote Monitoring Setup: Real-time generation tracking via mobile app / cloud monitoring portal.'),
      ]),
    ),
  ]);

  // =========================================================================
  // PAGE 4: EXECUTION PROCESS & SCOPE OF WORK
  // =========================================================================
  addLetterheadPage(4, [
    heading('6. PROJECT EXECUTION STEPS (FROM BOOKING TO COMMISSIONING)'),
    pw.SizedBox(height: 6),
    if (stepsMemory != null)
      pw.Container(
        height: 210,
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _border, width: 0.6),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
        ),
        padding: const pw.EdgeInsets.all(4),
        child: pw.Image(stepsMemory, fit: pw.BoxFit.contain),
      )
    else
      table(
        ['Step', 'Milestone', 'Key Deliverables'],
        const [
          ['01', 'Site Survey & 3D Design', 'Shadow analysis, roof assessment & layout finalization'],
          ['02', 'Portal & DISCOM Application', 'Feasibility approval & PM Surya Ghar registration'],
          ['03', 'Material Supply & Dispatch', 'ALMM modules, inverter, hot-dip GI structure & BOS'],
          ['04', 'Installation & Testing', 'Mechanical mounting, DC/AC cabling, earthing & LA'],
          ['05', 'Net-Metering & Handover', 'Bi-directional meter sync, commissioning & subsidy claim'],
        ],
        size: 8.2,
      ),
    pw.SizedBox(height: 10),
    heading('7. SCOPE OF WORK MATRIX'),
    pw.SizedBox(height: 6),
    pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.all(9),
          decoration: pw.BoxDecoration(
            color: _light,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
            border: pw.Border.all(color: _border, width: 0.6),
          ),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            t('GENSOLAR EPC SCOPE', size: 8.8, weight: pw.FontWeight.bold, color: _navy),
            pw.SizedBox(height: 5),
            bullet('Complete system engineering, 3D shadow layout & structural design.'),
            bullet('Supply, transport & unloading of all BOM materials at site.'),
            bullet('Installation, AC/DC wiring, chemical earthing & lightning arrestor.'),
            bullet('DISCOM net-metering coordination, inspection & commissioning.'),
            bullet('PM Surya Ghar portal registration & subsidy documentation support.'),
          ]),
        ),
      ),
      pw.SizedBox(width: 10),
      pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.all(9),
          decoration: pw.BoxDecoration(
            color: _tintAmber,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
            border: pw.Border.all(color: _amber, width: 0.6),
          ),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            t('CUSTOMER SCOPE', size: 8.8, weight: pw.FontWeight.bold, color: _orange),
            pw.SizedBox(height: 5),
            bullet('Provide shadow-free rooftop access, water & electricity during work.'),
            bullet('Submit KYC documents, latest electricity bill & bank passbook copy.'),
            bullet('Ensure roof waterproofing / civil readiness prior to installation.'),
            bullet('Provide safe storage space for materials during installation.'),
            bullet('Timely stage-wise payments as per the agreed payment schedule.'),
          ]),
        ),
      ),
    ]),
  ]);

  // =========================================================================
  // PAGE 5: MONTH-WISE & YEAR-WISE GENERATION CHARTS + PAYMENT TERMS
  // =========================================================================
  final maxMonthKwh = q.monthly.fold<double>(1, (a, m) => math.max(a, math.max(m.solarKwh, m.usageKwh)));
  final maxYearKwh = q.yearly.fold<double>(1, (a, y) => math.max(a, y.solarKwh));

  addLetterheadPage(5, [
    heading('8. MONTH-WISE & 25-YEAR ENERGY GENERATION ANALYSIS'),
    pw.SizedBox(height: 6),
    // Month-wise bar chart
    pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 6),
      decoration: pw.BoxDecoration(
        color: _light,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        border: pw.Border.all(color: _border, width: 0.6),
      ),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          t('Month-Wise Solar Generation vs Electricity Usage (kWh)', size: 8.4, weight: pw.FontWeight.bold, color: _navy),
          t('Green = Solar  |  Amber = Usage', size: 7.4, color: _muted),
        ]),
        pw.SizedBox(height: 6),
        pw.SizedBox(
          height: 92,
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              for (final m in q.monthly)
                pw.Expanded(
                  child: pw.Column(
                    mainAxisAlignment: pw.MainAxisAlignment.end,
                    children: [
                      t('${m.solarKwh.round()}', size: 5.8, color: _navy),
                      pw.SizedBox(height: 1),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        crossAxisAlignment: pw.CrossAxisAlignment.end,
                        children: [
                          pw.Container(
                            width: 8,
                            height: math.max(4, (m.solarKwh / maxMonthKwh) * 66),
                            color: _green,
                          ),
                          pw.SizedBox(width: 1.5),
                          pw.Container(
                            width: 8,
                            height: math.max(4, (m.usageKwh / maxMonthKwh) * 66),
                            color: _amber,
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 2),
                      t(m.label, size: 6.5, weight: pw.FontWeight.bold, color: _slate),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ]),
    ),
    pw.SizedBox(height: 7),
    // Year-wise 1 to 25 bar chart
    pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 6),
      decoration: pw.BoxDecoration(
        color: _light,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        border: pw.Border.all(color: _border, width: 0.6),
      ),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          t('Year-Wise Projected Solar Output (Year 1 to Year 25)', size: 8.4, weight: pw.FontWeight.bold, color: _navy),
          t('Yr 1: ${groupIndian(q.yearly.first.solarKwh)} kWh  ->  Yr 25: ${groupIndian(q.yearly.last.solarKwh)} kWh', size: 7.4, color: _green, weight: pw.FontWeight.bold),
        ]),
        pw.SizedBox(height: 6),
        pw.SizedBox(
          height: 78,
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              for (final y in q.yearly)
                pw.Expanded(
                  child: pw.Column(
                    mainAxisAlignment: pw.MainAxisAlignment.end,
                    children: [
                      pw.Container(
                        width: 7.5,
                        height: math.max(6, (y.solarKwh / maxYearKwh) * 58),
                        color: y.year % 5 == 0 ? _orange : _navy,
                      ),
                      pw.SizedBox(height: 2),
                      t('${y.year}', size: 5.8, color: _slate),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ]),
    ),
    pw.SizedBox(height: 8),
    heading('9. PAYMENT TERMS & SCHEDULE (10% / 85% / 05%)', bg: _orange),
    pw.SizedBox(height: 6),
    if (payMemory != null) ...[
      pw.Container(
        height: 86,
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.all(3),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _border, width: 0.5),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        ),
        child: pw.Image(payMemory, fit: pw.BoxFit.contain),
      ),
      pw.SizedBox(height: 6),
    ],
    table(
      ['Milestone', 'Stage Description', '%', 'Amount (INR)'],
      [
        for (final s in q.stages)
          [s.stage, s.description, '${s.pct}%', inr(s.amount)],
        ['Total Gross Payable', '100% Project Value (Central subsidy credited directly to customer)', '100%', inr(q.grossCost)],
      ],
      head: _navy,
      size: 7.6,
      cellPadV: 3.0,
      widths: const {
        0: pw.FlexColumnWidth(2.2),
        1: pw.FlexColumnWidth(4.8),
        2: pw.FlexColumnWidth(0.8),
        3: pw.FlexColumnWidth(1.8),
      },
    ),
  ]);

  // =========================================================================
  // PAGE 6: TERMS & CONDITIONS (DEDUPLICATED)
  // =========================================================================
  addLetterheadPage(6, [
    heading('10. TERMS & CONDITIONS'),
    pw.SizedBox(height: 8),
    bullet('Quotation Validity: This techno-commercial quotation is valid for 15 days from the date of issue (${p.dateLabel}). Prices are subject to revision in case of changes in GST, government duties, or OEM module tariffs.'),
    bullet('Subsidy Disbursal: PM Surya Ghar central subsidy (where applicable for Residential DCR on-grid systems) is disbursed directly by the Government of India into the beneficiary bank account post commissioning and inspection.'),
    bullet('DISCOM & Net-Metering Fees: Standard net-metering application support is included; any additional statutory DISCOM fees, transformer augmentation, or load enhancement charges (if required) shall be borne by the customer at actuals.'),
    bullet('Delivery & Installation Timeline: Material supply and complete mechanical/electrical installation will be completed within 15 to 25 working days from receipt of 10% advance, feasibility approval, and clear site handover.'),
    bullet('Civil & Roof Readiness: Standard non-penetrating / anchor-fastened elevated GI structure is included. Any major roof civil modification, crane/scaffolding beyond standard 2-floor height, or extra cable run beyond 25 meters will be billed at actuals.'),
    bullet('Generation Estimate Disclaimer: Solar energy generation figures are engineering estimates based on standard solar irradiance data and may vary with local weather, dust accumulation, shading, and grid uptime.'),
    bullet('Force Majeure: Gensolar shall not be liable for delays caused by extreme weather, government policy changes, DISCOM portal downtime, or events beyond reasonable control.'),
    bullet('Jurisdiction: All disputes arising out of this quotation or contract shall be subject to the exclusive jurisdiction of courts in Hyderabad, Telangana.'),
    pw.SizedBox(height: 12),
    heading('11. PAYMENT & BANKING INFORMATION', bg: _green),
    pw.SizedBox(height: 6),
    pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: _light,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
        border: pw.Border.all(color: _border, width: 0.6),
      ),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        kv('Beneficiary Name', kCompanyName, bold: true),
        kv('Mode of Payment', 'NEFT / RTGS / IMPS / Cheque / UPI favouring Genesis Poweronics India Pvt. Ltd.'),
        kv('Loan / EMI Assistance', 'Available through nationalized & private banks under JanSamarth / PM Surya Ghar portal.'),
        kv('GST Compliance', 'Tax invoice will be issued as per applicable HSN & GST rules.'),
      ]),
    ),
  ]);

  // =========================================================================
  // PAGE 7: SITE IMAGES (BEFORE / AFTER) + CONTACT & ACCEPTANCE
  // =========================================================================
  pw.Widget siteBox(String label, String caption) => pw.Expanded(
        child: pw.Container(
          height: 175,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            color: _light,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            border: pw.Border.all(color: _border, width: 0.9),
          ),
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: pw.BoxDecoration(
                  color: _navy,
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                ),
                child: t(label, size: 8.4, weight: pw.FontWeight.bold, color: PdfColors.white),
              ),
              pw.Column(children: [
                t('Site Photograph Area', size: 9.5, weight: pw.FontWeight.bold, color: _muted),
                pw.SizedBox(height: 3),
                t(caption, size: 7.8, color: _muted, align: pw.TextAlign.center),
              ]),
              t(p.sitePlace.isEmpty ? 'Project Site' : p.sitePlace, size: 7.8, color: _slate),
            ],
          ),
        ),
      );

  addLetterheadPage(7, [
    heading('12. SITE IMAGES & INSTALLATION VISUALIZATION'),
    pw.SizedBox(height: 8),
    pw.Row(children: [
      siteBox('BEFORE INSTALLATION', 'Existing rooftop condition & shadow-free area captured during site survey'),
      pw.SizedBox(width: 12),
      siteBox('AFTER INSTALLATION', 'Completed solar array, elevated GI structure & neat AC/DC cable routing'),
    ]),
    pw.SizedBox(height: 14),
    heading('13. DEDICATED PROJECT CONTACT', bg: _green),
    pw.SizedBox(height: 6),
    pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: _tintGreen,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
        border: pw.Border.all(color: _green, width: 0.7),
      ),
      child: pw.Column(children: [
        kv('Prepared By', preparedByLine, bold: true, color: _navy),
        kv('Direct Contact Mobile', contactPhone, bold: true, color: _green),
        kv('Company', kCompanyName),
        kv('Proposal Reference & Date', '${p.quoteNumber.isEmpty ? 'GS-QUOTE' : p.quoteNumber}  |  ${p.dateLabel}'),
      ]),
    ),
    pw.SizedBox(height: 14),
    heading('14. CUSTOMER ACCEPTANCE & AUTHORIZATION'),
    pw.SizedBox(height: 6),
    t(
      'We accept this techno-commercial quotation (${p.quoteNumber}) for ${q.title} at ${p.sitePlace.isEmpty ? 'the project site' : p.sitePlace} for a total gross value of ${inr(q.grossCost)} and authorize Genesis Poweronics India Private Limited (Gensolar) to proceed with engineering, supply, installation, and DISCOM net-metering.',
      size: 8.4,
      height: 1.6,
    ),
    pw.SizedBox(height: 16),
    table(
      ['FOR GENSOLAR (AUTHORIZED SIGNATORY)', 'CUSTOMER ACCEPTANCE'],
      [
        [
          '\n\n\n$preparedByLine\nMobile: $contactPhone\nDate: ${p.dateLabel}',
          '\n\n\n${p.customerName.isEmpty ? 'Customer Name' : p.customerName}${p.customerMobile.isEmpty ? '' : ' (${p.customerMobile})'}\nSignature & Date',
        ],
      ],
      size: 8.4,
      cellPadV: 8,
      widths: const {0: pw.FlexColumnWidth(1), 1: pw.FlexColumnWidth(1)},
    ),
  ]);

  return doc.save();
}
