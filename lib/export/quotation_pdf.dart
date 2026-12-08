import 'dart:math' as math;
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../core/calc.dart';
import '../core/quotation.dart';
import 'text_clean.dart';

const String kCompanyName = 'Genesis Poweronics India Private Limited (Gensolar)';

const _navy = PdfColor.fromInt(0xFF0F2942);
const _green = PdfColor.fromInt(0xFF047857);
const _amber = PdfColor.fromInt(0xFFD97706);
const _slate = PdfColor.fromInt(0xFF334155);
const _muted = PdfColor.fromInt(0xFF64748B);
const _light = PdfColor.fromInt(0xFFF8FAFC);
const _border = PdfColor.fromInt(0xFFCBD5E1);

/// Builds the quotation (10 sections, one per page, more pages if a section is long) on the Gensolar letterhead. [header] and [footer] are the letterhead
/// images; the same page flow is used by every place that creates a quotation.
Future<Uint8List> buildQuotationPdf(Quotation q, {required Uint8List header, required Uint8List footer}) async {
  final p = q.i;
  final headerImg = pw.MemoryImage(header);
  final footerImg = pw.MemoryImage(footer);

  final doc = pw.Document(title: '${cleanText(q.title)} - Gensolar quotation', author: 'Gensolar');

  pw.Text t(String s, {double size = 9.2, pw.FontWeight? weight, PdfColor color = _slate, pw.TextAlign? align, double? height}) =>
      pw.Text(cleanText(s), textAlign: align, style: pw.TextStyle(fontSize: size, fontWeight: weight, color: color, lineSpacing: height));

  pw.Widget heading(String s) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: const pw.BoxDecoration(color: _navy, borderRadius: pw.BorderRadius.all(pw.Radius.circular(4))),
        child: pw.Text(cleanText(s), style: pw.TextStyle(color: PdfColors.white, fontSize: 10, fontWeight: pw.FontWeight.bold)),
      );

  pw.Widget kv(String k, String v, {bool bold = false, PdfColor? color}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Expanded(flex: 4, child: t(k, weight: bold ? pw.FontWeight.bold : null)),
          pw.SizedBox(width: 8),
          pw.Expanded(flex: 6, child: t(v, color: color ?? _navy, weight: bold ? pw.FontWeight.bold : null, align: pw.TextAlign.right)),
        ]),
      );

  pw.Widget table(List<String> headers, List<List<String>> rows, {PdfColor head = _navy, double size = 8.5, Map<int, pw.TableColumnWidth>? widths}) =>
      pw.TableHelper.fromTextArray(
        headerStyle: pw.TextStyle(color: PdfColors.white, fontSize: size, fontWeight: pw.FontWeight.bold),
        headerDecoration: pw.BoxDecoration(color: head),
        cellStyle: pw.TextStyle(fontSize: size, color: _slate),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        border: pw.TableBorder.all(color: _border, width: 0.6),
        columnWidths: widths,
        headers: [for (final h in headers) cleanText(h)],
        data: [
          for (final r in rows) [for (final c in r) cleanText(c)]
        ],
      );

  pw.Widget bullets(List<String> items, {double size = 9.2}) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        for (final s in items)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 5),
            child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Padding(padding: const pw.EdgeInsets.only(top: 3.5, right: 6), child: pw.Container(width: 3.5, height: 3.5, color: _green)),
              pw.Expanded(child: t(s, size: size, height: 2)),
            ]),
          ),
      ]);

  // Each section starts on a new page and flows onto extra pages if it is long, so nothing is cut off.
  final body = <pw.Widget>[];
  void section(String tag, List<pw.Widget> children) {
    if (body.isNotEmpty) body.add(pw.NewPage());
    pw.Widget pad(pw.Widget w) => pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 28), child: w);
    body.add(pad(pw.Text(cleanText(tag.toUpperCase()), style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: _green))));
    body.add(pw.SizedBox(height: 8));
    body.addAll(children.map(pad));
  }

  final kwTxt = trimNum(q.capacityKwp);

  // ---------- 1. cover ----------
  section('Techno-commercial solar proposal', [
      pw.SizedBox(height: 10),
      pw.Container(
        padding: const pw.EdgeInsets.all(16),
        decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _green, width: 1.5), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8))),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          t('TECHNO-COMMERCIAL PROPOSAL FOR', size: 9, weight: pw.FontWeight.bold, color: _green),
          pw.SizedBox(height: 6),
          t(q.title.toUpperCase(), size: 16.5, weight: pw.FontWeight.bold, color: _navy),
          pw.SizedBox(height: 8),
          t('$kwTxt kWp ${p.moduleStandard} ${p.systemType} (${p.phaseType}) rooftop solar photovoltaic power plant', size: 10),
        ]),
      ),
      pw.SizedBox(height: 16),
      heading('CLIENT AND SITE INFORMATION'),
      pw.SizedBox(height: 8),
      pw.Container(
        padding: const pw.EdgeInsets.all(12),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _border), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6))),
        child: pw.Column(children: [
          kv('Proposal reference no.', p.quoteNumber, bold: true),
          kv('Date of issue', p.dateLabel),
          kv('Prepared for', p.customerName.isEmpty ? '-' : p.customerName, bold: true),
          kv('Mobile number', p.customerMobile.isEmpty ? '-' : p.customerMobile),
          kv('Site location / place', p.sitePlace.isEmpty ? '-' : p.sitePlace),
          if (p.usc.isNotEmpty) kv('Service connection (USC) no.', p.usc),
          kv('Plant title', q.title),
          kv('Consumer category', '${p.consumerCategory} (${p.phaseType})'),
          kv('Proposed system capacity', '${q.capacityKwp.toStringAsFixed(2)} kWp (${p.panelCount} x ${p.panelWp}Wp ${p.moduleStandard})', bold: true, color: _green),
          if (p.preparedBy.isNotEmpty) kv('Prepared by', '${p.preparedBy}${p.preparedByRole.isEmpty ? '' : ', ${p.preparedByRole}'}${p.preparedByMobile.isEmpty ? '' : ' (${p.preparedByMobile})'}'),
        ]),
      ),
      pw.SizedBox(height: 16),
      heading('EXECUTIVE FINANCIAL SNAPSHOT'),
      pw.SizedBox(height: 8),
      pw.Row(children: [
        for (final c in <(String, String, PdfColor)>[
          ('Gross turnkey cost', inr(q.grossCost), _navy),
          ('PM Surya Ghar subsidy', q.subsidy > 0 ? '- ${inr(q.subsidy)}' : 'Not applicable', _green),
          ('Net payable amount', inr(q.netPayable), _amber),
          ('Est. payback period', q.payback == null ? '-' : '${fmt1(q.payback!)} years', _navy),
        ])
          pw.Expanded(
            child: pw.Container(
              margin: const pw.EdgeInsets.only(right: 6),
              padding: const pw.EdgeInsets.all(9),
              decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _border), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6))),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                t(c.$1, size: 7.5, color: _muted),
                pw.SizedBox(height: 4),
                t(c.$2, size: 10.5, weight: pw.FontWeight.bold, color: c.$3),
              ]),
            ),
          ),
      ]),
      pw.SizedBox(height: 10),
      pw.Row(children: [
        for (final c in <(String, String)>[
          ('Generation per year', '${groupIndian(q.annualGen)} kWh'),
          ('First-year saving', inr(q.annualSavings)),
          ('25-year saving', inr(q.est.lifetimeSaving)),
        ])
          pw.Expanded(
            child: pw.Container(
              margin: const pw.EdgeInsets.only(right: 6),
              padding: const pw.EdgeInsets.all(9),
              decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _border), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6))),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                t(c.$1, size: 7.5, color: _muted),
                pw.SizedBox(height: 4),
                t(c.$2, size: 10, weight: pw.FontWeight.bold, color: _navy),
              ]),
            ),
          ),
      ]),
      pw.SizedBox(height: 14),
      t('Submitted by: $kCompanyName - rooftop solar EPC', size: 8.5, weight: pw.FontWeight.bold, color: _navy),
  ]);

  // ---------- 2. about ----------
  section('Company profile', [
      heading('ABOUT GENSOLAR'),
      pw.SizedBox(height: 10),
      t(
        'Gensolar, from Genesis Poweronics India Private Limited (Genesis Group), delivers rooftop and commercial solar PV power plants in Telangana, Andhra Pradesh and across India. We supply ALMM-listed DCR and Non-DCR modules and handle DISCOM net-metering and PM Surya Ghar subsidy paperwork from start to finish.',
        size: 9.5,
        height: 2.5,
      ),
      pw.SizedBox(height: 14),
      heading('CORE ENGINEERING STRENGTHS'),
      pw.SizedBox(height: 8),
      bullets([
        'End-to-end DISCOM net-metering liaison and national portal subsidy processing.',
        'ALMM-listed solar PV modules with 25-year linear power warranty.',
        '6x8 south-facing, wind-tested hot-dip galvanized mounting structures, laid out to avoid shading.',
        'Wi-Fi inverter cloud monitoring (SolisCloud, Solarman, Growatt, Sungrow, GoodWe and others) with live O&M alerts.',
        'Dedicated post-commissioning operations and maintenance team.',
      ], size: 9.5),
      pw.SizedBox(height: 12),
      heading('QUALITY AND SAFETY'),
      pw.SizedBox(height: 8),
      t(
        'All installations follow IEC 61215, IEC 61730, IS 14286, CEA technical standards for grid connectivity and DISCOM net-metering safety rules, with AC and DC surge protection, chemical earthing and a lightning arrestor.',
        size: 9.5,
        height: 2.5,
      ),
  ]);

  // ---------- 3. roadmap + price ----------
  section('Execution roadmap and price schedule', [
      heading('MISSION AND VISION'),
      pw.SizedBox(height: 6),
      t('Mission: to speed up clean-energy adoption with reliable engineering, transparent pricing and 25-year performance peace of mind.\nVision: clean, affordable, self-reliant rooftop solar for every home and business.', size: 9, height: 2.2),
      pw.SizedBox(height: 12),
      heading('5-STEP SOLAR EXECUTION PROCESS'),
      pw.SizedBox(height: 6),
      pw.Row(children: [
        for (final s in ['1. Site survey', '2. Design', '3. Material supply', '4. Installation', '5. Net-meter and subsidy'])
          pw.Expanded(
            child: pw.Container(
              margin: const pw.EdgeInsets.only(right: 4),
              padding: const pw.EdgeInsets.all(6),
              decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _border), borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4))),
              child: t(s, size: 7.8, weight: pw.FontWeight.bold, color: _navy, align: pw.TextAlign.center),
            ),
          ),
      ]),
      pw.SizedBox(height: 14),
      heading('COMMERCIAL PRICE SCHEDULE (TURNKEY EPC)'),
      pw.SizedBox(height: 8),
      table(
        ['Description', 'Capacity', 'Rate / kW', 'Amount (INR)'],
        [
          ['${q.title} (${p.moduleStandard}, ${p.systemType}, ${p.phaseType})', '${q.capacityKwp.toStringAsFixed(2)} kWp', inr(p.ratePerKw), inr(q.basicCost)],
          ['GST @ ${trimNum(p.gstPercent)}%', '-', '${trimNum(p.gstPercent)}%', inr(q.gstAmount)],
          ['Gross turnkey project value (incl. GST)', '-', '-', inr(q.grossCost)],
          ['Less: PM Surya Ghar subsidy (direct bank transfer)', p.consumerCategory, p.moduleStandard, q.subsidy > 0 ? '- ${inr(q.subsidy)}' : 'Not applicable'],
          ['EFFECTIVE NET CUSTOMER INVESTMENT', '-', '-', inr(q.netPayable)],
        ],
        widths: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(1.4), 2: const pw.FlexColumnWidth(1.4), 3: const pw.FlexColumnWidth(1.8)},
      ),
  ]);

  // ---------- 4. terms + annexure A ----------
  section('Commercial terms and Annexure A', [
      heading('COMMERCIAL TERMS AND VALIDITY'),
      pw.SizedBox(height: 6),
      bullets([
        'Proposal validity: 15 calendar days from the date of issue (${p.dateLabel}).',
        'GST: ${trimNum(p.gstPercent)}% composite GST is applied as per the solar EPC notification.',
        'Government subsidy: paid directly to the customer bank account through the PM Surya Ghar national portal after net-meter commissioning. Eligibility is for residential DCR systems.',
        'DISCOM fees: statutory application fees and bi-directional meter charges are included as per the package scope.',
      ]),
      pw.SizedBox(height: 10),
      heading('PAYMENT DETAILS'),
      pw.SizedBox(height: 6),
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _border)),
        child: pw.Column(children: [
          kv('Payable to', 'Genesis Poweronics India Private Limited', bold: true),
          kv('Payment reference', '${p.quoteNumber} / ${p.customerName.isEmpty ? 'Customer' : p.customerName}'),
          kv('Bank account details', 'Shared in writing with the order confirmation'),
        ]),
      ),
      pw.SizedBox(height: 12),
      heading('ANNEXURE A - TECHNICAL DESIGN SUMMARY'),
      pw.SizedBox(height: 6),
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _border)),
        child: pw.Column(children: [
          kv('Plant name / title', q.title),
          kv('Site location', p.sitePlace.isEmpty ? '-' : p.sitePlace),
          kv('Solar PV array rating', '${q.capacityKwp.toStringAsFixed(2)} kWp (${p.panelCount} x ${p.panelWp}Wp)'),
          kv('Module technology', '${p.moduleStandard} ALMM Mono PERC / N-Type TOPCon Bifacial'),
          kv('Mounting structure', '6x8 south-facing galvanized elevated structure (15 to 18 degree tilt)'),
          kv('Estimated annual generation', '${groupIndian(q.annualGen)} kWh / year (${q.dailyGen.toStringAsFixed(1)} kWh/day average)'),
          kv('Customer average monthly use', '${groupIndian(p.monthlyUnits)} kWh at Rs. ${trimNum(p.tariff)} per unit'),
        ]),
      ),
  ]);

  // ---------- 5. annexure B and C ----------
  section('Annexures B and C - standards and safety', [
      heading('ANNEXURE B - GRID INTERCONNECTION AND NET-METERING'),
      pw.SizedBox(height: 8),
      t(
        '1. Anti-islanding: the inverter isolates within 2 seconds during a grid outage (IEEE 1547 / IEC 62116).\n'
        '2. Power quality: total harmonic distortion below 3%, power factor above 0.99.\n'
        '3. Bi-directional metering: a DISCOM-tested smart net meter records import and export units for monthly net billing.\n'
        '4. Remote telemetry: the Wi-Fi / 4G data logger connects to the Gensolar live monitoring app.',
        size: 9.2,
        height: 2.4,
      ),
      pw.SizedBox(height: 14),
      heading('ANNEXURE C - STRUCTURAL AND ELECTRICAL SAFETY CHECKLIST'),
      pw.SizedBox(height: 8),
      table(['Safety parameter', 'Engineering specification', 'Standard'], [
        ['Wind speed tolerance', 'Up to 150 km/h, hot-dip GI structure', 'IS 875 Part 3'],
        ['DC surge protection', 'Type-II 1000V DC SPD with string fuse', 'IEC 61643-31'],
        ['AC surge protection', 'Type-II AC SPD with MCB / RCCB isolator', 'IS/IEC 60947'],
        ['Earthing resistance', 'Below 2 ohms, triple chemical copper earthing', 'IS 3043'],
        ['Lightning protection', 'Copper spike / ESE arrestor with independent pit', 'IEC 62305'],
        ['Roof waterproofing', 'Chemical anchoring with waterproof sealant', 'Zero-leak EPC'],
      ]),
  ]);

  // ---------- 6. payments + timeline ----------
  section('Payment schedule and project timeline', [
      heading('PAYMENT MILESTONES'),
      pw.SizedBox(height: 8),
      table(['Stage', 'Milestone description', '% share', 'Amount (INR)'], [
        for (final s in q.stages) [s.stage, s.description, '${s.pct}%', inr(s.amount)],
      ], widths: {0: const pw.FlexColumnWidth(1), 1: const pw.FlexColumnWidth(5), 2: const pw.FlexColumnWidth(1), 3: const pw.FlexColumnWidth(2)}),
      pw.SizedBox(height: 16),
      heading('EXECUTION TIMELINE (15 TO 21 WORKING DAYS)'),
      pw.SizedBox(height: 8),
      table(['Day window', 'Activity', 'Responsibility'], [
        ['Day 1 - 3', 'Final site survey, shadow audit and DISCOM feasibility application', 'Gensolar engineering'],
        ['Day 4 - 7', 'Material dispatch (panels, inverter, GI structure, ACDB / DCDB)', 'Gensolar logistics'],
        ['Day 8 - 12', 'Structure erection, module mounting, DC / AC wiring and earthing', 'Gensolar site team'],
        ['Day 13 - 17', 'DISCOM inspection, bi-directional meter installation and sync', 'Gensolar liaison'],
        ['Day 18 - 21', 'App onboarding, commissioning report and subsidy claim', 'Gensolar and customer'],
      ], head: _green),
  ]);

  // ---------- 7. BOM ----------
  section('Bill of materials (14 items)', [
      heading('BILL OF MATERIALS - ${q.title.toUpperCase()}'),
      pw.SizedBox(height: 6),
      table(
        ['Sl.', 'Component', 'Technical specification', 'Make / brand', 'Qty'],
        [for (final b in q.bom) ['${b.slNo}', b.component, b.specification, b.make, b.qty]],
        size: 7.4,
        widths: {
          0: const pw.FixedColumnWidth(22),
          1: const pw.FlexColumnWidth(2.2),
          2: const pw.FlexColumnWidth(3.6),
          3: const pw.FlexColumnWidth(1.7),
          4: const pw.FixedColumnWidth(48),
        },
      ),
  ]);

  // ---------- 8. generation: month-wise, then year-wise below ----------
  final maxM = q.monthly.fold<double>(100, (m, e) => math.max(m, math.max(e.solarKwh, e.usageKwh)));
  final maxY = q.yearly.fold<double>(100, (m, e) => math.max(m, math.max(e.solarKwh, e.usageKwh)));
  const barArea = 70.0;
  pw.Widget legend() => pw.Row(children: [
        pw.Container(width: 8, height: 8, color: _green),
        pw.SizedBox(width: 4),
        t('Solar generation', size: 7.5, color: _muted),
        pw.SizedBox(width: 12),
        pw.Container(width: 8, height: 8, color: _amber),
        pw.SizedBox(width: 4),
        t('Electricity usage', size: 7.5, color: _muted),
      ]);

  section('Energy generation forecast - month-wise and year-wise', [
      heading('MONTH-WISE SOLAR GENERATION AND USAGE (kWh)'),
      pw.SizedBox(height: 6),
      pw.Container(
        height: 112,
        padding: const pw.EdgeInsets.fromLTRB(6, 8, 6, 5),
        decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _border)),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          for (final m in q.monthly)
            pw.Expanded(
              child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
                pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                  pw.Container(width: 7, height: math.max(3, m.solarKwh / maxM * barArea), color: _green),
                  pw.SizedBox(width: 1.5),
                  pw.Container(width: 7, height: math.max(3, m.usageKwh / maxM * barArea), color: _amber),
                ]),
                pw.SizedBox(height: 3),
                t(m.label, size: 6.5),
              ]),
            ),
        ]),
      ),
      pw.SizedBox(height: 4),
      legend(),
      pw.SizedBox(height: 4),
      table(
        ['', for (final m in q.monthly) m.label],
        [
          ['Solar', for (final m in q.monthly) groupIndian(m.solarKwh)],
          ['Usage', for (final m in q.monthly) groupIndian(m.usageKwh)],
        ],
        size: 6.2,
        widths: {0: const pw.FixedColumnWidth(30)},
      ),
      pw.SizedBox(height: 10),
      // year-wise sits directly below the month-wise graph
      heading('YEAR-WISE GENERATION AND USAGE (25-YEAR LIFE)'),
      pw.SizedBox(height: 6),
      pw.Container(
        height: 124,
        padding: const pw.EdgeInsets.fromLTRB(6, 8, 6, 5),
        decoration: pw.BoxDecoration(color: _light, border: pw.Border.all(color: _border)),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          for (final y in q.yearly)
            pw.Expanded(
              child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
                pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                  pw.Container(width: 4, height: math.max(3, y.solarKwh / maxY * 84), color: _green),
                  pw.SizedBox(width: 0.8),
                  pw.Container(width: 4, height: math.max(3, y.usageKwh / maxY * 84), color: _amber),
                ]),
                pw.SizedBox(height: 3),
                t(y.year == 1 || y.year % 5 == 0 ? '${y.year}' : '', size: 6.5),
              ]),
            ),
        ]),
      ),
      pw.SizedBox(height: 4),
      pw.Row(children: [legend(), pw.Spacer(), t('Bottom numbers are years', size: 7, color: _muted)]),
      pw.SizedBox(height: 4),
      table(
        ['Year', 'Generation (kWh)', 'Usage (kWh)', 'Cumulative saving (INR)'],
        [
          for (final y in q.yearly.where((e) => e.year == 1 || e.year == 5 || e.year == 10 || e.year == 15 || e.year == 20 || e.year == 25))
            ['Year ${y.year}', groupIndian(y.solarKwh), groupIndian(y.usageKwh), inr(y.cumulativeSavings)],
        ],
        size: 7.4,
      ),
      pw.SizedBox(height: 6),
      t(
        '25-year saving: ${inr(q.est.lifetimeSaving)} (tariff rising ${trimNum(p.escalationPct)}% a year, panel output falling ${trimNum(p.degradationPct)}% a year). Figures are estimates and depend on weather and actual use.',
        size: 8,
        color: _muted,
        height: 1.8,
      ),
  ]);

  // ---------- 9. scope ----------
  section('Turnkey scope of work', [
      heading('GENSOLAR EPC SCOPE OF WORK'),
      pw.SizedBox(height: 8),
      bullets([
        'Detailed engineering design, shadow-free 6x8 south-tilt layout and single-line diagram (SLD).',
        'Supply of ALMM solar modules, grid-tie inverter, hot-dip GI structure, ACDB, DCDB, cables and protection.',
        'Complete roof mechanical erection with chemical anchor fasteners and weatherproof sealing.',
        'AC / DC wiring in UV-stabilized PVC conduits, earthing pits and lightning arrestor installation.',
        'DISCOM feasibility approval, bi-directional net-meter installation and PM Surya Ghar portal registration.',
        'Testing, synchronization, customer training and live mobile-app monitoring setup.',
      ]),
      pw.SizedBox(height: 12),
      heading('CUSTOMER SCOPE'),
      pw.SizedBox(height: 8),
      bullets([
        'Give shadow-free roof access, safe material storage space, and water and power during installation.',
        'Provide KYC documents (electricity bill / USC number, Aadhaar, cancelled cheque) for the DISCOM and subsidy portal.',
        'Keep Wi-Fi internet available near the inverter for continuous cloud monitoring.',
      ]),
  ]);

  // ---------- 10. warranty + acceptance ----------
  section('Warranties, terms and acceptance', [
      heading('WARRANTY COVERAGE'),
      pw.SizedBox(height: 8),
      table(['Equipment / service', 'Warranty duration', 'Coverage terms'], [
        ['Solar PV modules', '25 years performance / 12 years product', 'Linear output of at least 84.8% at year 25'],
        ['Grid-tie solar inverter', '5 to 10 years manufacturer warranty', 'Repair or replacement as per OEM terms'],
        ['Mounting structure (GI)', '10 years structural anti-corrosion', 'Hot-dip galvanized, 80+ micron coating'],
        ['EPC workmanship and CMC', '5 years comprehensive maintenance', 'Periodic support as per package'],
      ]),
      pw.SizedBox(height: 16),
      heading('ACCEPTANCE AND AUTHORIZATION'),
      pw.SizedBox(height: 8),
      t(
        'We accept the techno-commercial proposal (${p.quoteNumber}) for ${q.title} at ${p.sitePlace.isEmpty ? 'the site' : p.sitePlace} and authorize Genesis Poweronics India Private Limited (Gensolar) to proceed with engineering, supply and DISCOM net-metering.',
        size: 9,
        height: 2.2,
      ),
      pw.SizedBox(height: 26),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Container(
          width: 215,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: _border)),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            t('FOR GENSOLAR', size: 8.5, weight: pw.FontWeight.bold, color: _navy),
            pw.SizedBox(height: 34),
            pw.Divider(color: _border),
            t(p.preparedBy.isEmpty ? 'Authorized signatory' : '${p.preparedBy}${p.preparedByRole.isEmpty ? '' : ', ${p.preparedByRole}'}', size: 8, color: _muted),
          ]),
        ),
        pw.Container(
          width: 215,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: _border)),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            t('CUSTOMER ACCEPTANCE', size: 8.5, weight: pw.FontWeight.bold, color: _navy),
            pw.SizedBox(height: 22),
            t('${p.customerName}${p.customerMobile.isEmpty ? '' : ' (${p.customerMobile})'}', size: 8),
            pw.SizedBox(height: 4),
            pw.Divider(color: _border),
            t('Signature and date', size: 8, color: _muted),
          ]),
        ),
      ]),
      pw.SizedBox(height: 8),
  ]);

  // Fixed box for each letterhead image: an Image with only a fit mode takes all the height it is offered.
  final pageW = PdfPageFormat.a4.width;
  final hs = _pngSize(header) ?? (2067, 170);
  final fs = _pngSize(footer) ?? (2067, 371);
  final headerH = pageW * hs.$2 / hs.$1;
  final footerH = pageW * fs.$2 / fs.$1;

  doc.addPage(pw.MultiPage(
    // zero margin: the letterhead images run edge to edge, the body is padded section by section
    pageTheme: pw.PageTheme(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero),
    // letterhead top, then plant title | place | mobile and the reference on every page
    header: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Image(headerImg, width: pageW, height: headerH, fit: pw.BoxFit.fill),
      pw.SizedBox(height: 6),
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 28),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: const pw.BoxDecoration(color: _light, borderRadius: pw.BorderRadius.all(pw.Radius.circular(4))),
            child: pw.Text(cleanText(q.headline), maxLines: 2, style: pw.TextStyle(fontSize: 8.6, fontWeight: pw.FontWeight.bold, color: _navy)),
          ),
          pw.SizedBox(height: 4),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
            pw.Text(cleanText('Ref: ${p.quoteNumber}  |  Page ${ctx.pageNumber} of ${ctx.pagesCount}'), style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ]),
          pw.SizedBox(height: 3),
          pw.Divider(color: _border, height: 1),
          pw.SizedBox(height: 8),
        ]),
      ),
    ]),
    footer: (ctx) => pw.Column(mainAxisSize: pw.MainAxisSize.min, crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.SizedBox(height: 6),
      pw.Image(footerImg, width: pageW, height: footerH, fit: pw.BoxFit.fill),
    ]),
    build: (ctx) => body,
  ));

  return doc.save();
}

/// Reads the width and height of a PNG without decoding it (null for other formats).
(int, int)? _pngSize(Uint8List b) {
  if (b.length < 24 || b[0] != 0x89 || b[1] != 0x50 || b[2] != 0x4E || b[3] != 0x47) return null;
  int u32(int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  final w = u32(16), h = u32(20);
  return (w > 0 && h > 0) ? (w, h) : null;
}
