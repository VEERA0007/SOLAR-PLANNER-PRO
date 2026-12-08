import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../core/calc.dart';
import '../core/quotation.dart';

const _navy = '0F2942';
const _green = '047857';
const _amber = 'D97706';
const _slate = '334155';
const _muted = '64748B';
const _border = 'CBD5E1';
const _light = 'F1F5F9';

const int _textWidth = 10178; // A4 width 11906 minus two 864 margins (twips)

String _esc(String s) => s
    .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _run(String text, {bool bold = false, int size = 19, String color = _slate}) =>
    '<w:r><w:rPr>${bold ? '<w:b/>' : ''}<w:color w:val="$color"/><w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr>'
    '<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';

String _para(
  String text, {
  bool bold = false,
  int size = 19,
  String color = _slate,
  String align = 'left',
  int before = 0,
  int after = 80,
  bool pageBreakBefore = false,
  String? fill,
  int indent = 0,
}) {
  final lines = text.split('\n');
  final runs = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) runs.write('<w:r><w:br/></w:r>');
    runs.write(_run(lines[i], bold: bold, size: size, color: color));
  }
  return '<w:p><w:pPr>${pageBreakBefore ? '<w:pageBreakBefore/>' : ''}'
      '${fill != null ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>' : ''}'
      '<w:spacing w:before="$before" w:after="$after"/>'
      '${indent > 0 ? '<w:ind w:left="$indent"/>' : ''}<w:jc w:val="$align"/></w:pPr>$runs</w:p>';
}

String _heading(String text, {bool pageBreakBefore = false}) =>
    _para(' $text', bold: true, size: 21, color: 'FFFFFF', fill: _navy, before: 120, after: 100, pageBreakBefore: pageBreakBefore);

String _bullet(String text) =>
    '<w:p><w:pPr><w:spacing w:before="0" w:after="70"/><w:ind w:left="300" w:hanging="220"/></w:pPr>'
    '${_run('•  ', bold: true, color: _green)}${_run(text)}</w:p>';

String _tc(String inner, int width, {String? fill, String borders = ''}) =>
    '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>${fill != null ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>' : ''}$borders</w:tcPr>$inner</w:tc>';

String _tblStart(List<int> widths, {bool borders = true}) {
  final b = borders
      ? '<w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="$_border"/><w:left w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
          '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="$_border"/><w:right w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
          '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="$_border"/><w:insideV w:val="single" w:sz="4" w:space="0" w:color="$_border"/></w:tblBorders>'
      : '';
  return '<w:tbl><w:tblPr><w:tblW w:w="${widths.fold(0, (a, b) => a + b)}" w:type="dxa"/>$b<w:tblLayout w:type="fixed"/>'
      '<w:tblCellMar><w:top w:w="40" w:type="dxa"/><w:left w:w="70" w:type="dxa"/><w:bottom w:w="40" w:type="dxa"/><w:right w:w="70" w:type="dxa"/></w:tblCellMar></w:tblPr>'
      '<w:tblGrid>${[for (final w in widths) '<w:gridCol w:w="$w"/>'].join()}</w:tblGrid>';
}

/// Table with a coloured header row. [widths] are shares, scaled to the page width.
String _table(List<String> headers, List<List<String>> rows, {List<int>? shares, String head = _navy, int size = 17}) {
  final s = shares ?? List<int>.filled(headers.length, 1);
  final total = s.fold(0, (a, b) => a + b);
  final w = [for (final x in s) (_textWidth * x / total).floor()];
  final b = StringBuffer(_tblStart(w));
  b.write('<w:tr><w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>');
  for (var i = 0; i < headers.length; i++) {
    b.write(_tc(_para(headers[i], bold: true, size: size, color: 'FFFFFF', after: 0), w[i], fill: head));
  }
  b.write('</w:tr>');
  for (final r in rows) {
    b.write('<w:tr><w:trPr><w:cantSplit/></w:trPr>');
    for (var i = 0; i < r.length; i++) {
      b.write(_tc(_para(r[i], size: size, after: 0), w[i]));
    }
    b.write('</w:tr>');
  }
  b.write('</w:tbl>');
  b.write(_para('', after: 60, size: 8));
  return b.toString();
}

/// Label / value rows.
String _kv(List<(String, String)> rows) {
  final w = [(_textWidth * .38).floor(), (_textWidth * .62).floor()];
  final b = StringBuffer(_tblStart(w));
  for (final r in rows) {
    b.write('<w:tr><w:trPr><w:cantSplit/></w:trPr>');
    b.write(_tc(_para(r.$1, size: 18, after: 0, color: _muted), w[0], fill: _light));
    b.write(_tc(_para(r.$2, size: 18, after: 0, bold: true, color: _navy), w[1]));
    b.write('</w:tr>');
  }
  b.write('</w:tbl>');
  b.write(_para('', after: 60, size: 8));
  return b.toString();
}

/// One row of bars made from shaded table cells, so the chart works in any Word viewer.
String _barTable(List<(String label, double a, double b)> data, double maxV, {int rowTwips = 200, int cells = 16, int fontSize = 14}) {
  const cellW = 150, labelW = 760, valW = 760;
  final widths = [labelW, for (var i = 0; i < cells; i++) cellW, valW, for (var i = 0; i < cells; i++) cellW, valW];
  final out = StringBuffer(_tblStart(widths, borders: false));
  const noB = '<w:tcBorders><w:top w:val="nil"/><w:left w:val="nil"/><w:bottom w:val="nil"/><w:right w:val="nil"/></w:tcBorders>';
  String tiny(String text, {String color = _slate, String align = 'left'}) =>
      '<w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="$rowTwips" w:lineRule="exact"/><w:jc w:val="$align"/></w:pPr>${text.isEmpty ? '' : _run(text, size: fontSize, color: color)}</w:p>';
  for (final d in data) {
    final ka = d.$2 <= 0 ? 0 : math.max(1, (d.$2 / maxV * cells).round());
    final kb = d.$3 <= 0 ? 0 : math.max(1, (d.$3 / maxV * cells).round());
    out.write('<w:tr><w:trPr><w:trHeight w:val="$rowTwips" w:hRule="exact"/></w:trPr>');
    out.write(_tc(tiny(d.$1), labelW, borders: noB));
    for (var i = 0; i < cells; i++) {
      out.write(_tc(tiny(''), cellW, fill: i < ka ? _green : null, borders: noB));
    }
    out.write(_tc(tiny(groupIndian(d.$2), align: 'right'), valW, borders: noB));
    for (var i = 0; i < cells; i++) {
      out.write(_tc(tiny(''), cellW, fill: i < kb ? _amber : null, borders: noB));
    }
    out.write(_tc(tiny(groupIndian(d.$3), align: 'right'), valW, borders: noB));
    out.write('</w:tr>');
  }
  out.write('</w:tbl>');
  return out.toString();
}

String _legend() => '<w:p><w:pPr><w:spacing w:before="40" w:after="80"/></w:pPr>'
    '<w:r><w:rPr><w:color w:val="$_green"/><w:sz w:val="18"/></w:rPr><w:t xml:space="preserve">■ </w:t></w:r>${_run('Solar generation (kWh)   ', size: 16, color: _muted)}'
    '<w:r><w:rPr><w:color w:val="$_amber"/><w:sz w:val="18"/></w:rPr><w:t xml:space="preserve">■ </w:t></w:r>${_run('Electricity usage (kWh)', size: 16, color: _muted)}</w:p>';

int _pngSize(Uint8List b, int offset) => ByteData.sublistView(b).getUint32(offset);

String _imageXml(int rId, int id, String name, int cx, int cy) =>
    '<w:p><w:pPr><w:spacing w:before="0" w:after="0"/><w:ind w:left="-864" w:right="-864"/></w:pPr><w:r><w:drawing>'
    '<wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$id" name="$name"/>'
    '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
    '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="$id" name="$name.png"/><pic:cNvPicPr/></pic:nvPicPr>'
    '<pic:blipFill><a:blip r:embed="rId$rId"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
    '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
    '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';

const _ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"';

/// The same 10-section quotation as the PDF, as a real Word (.docx) file on the Gensolar letterhead.
/// The letterhead sits in the page header and footer, and the plant title | place | mobile line is repeated
/// at the top of every page.
Uint8List buildQuotationDocx(Quotation q, {required Uint8List header, required Uint8List footer}) {
  final p = q.i;
  const pageW = 7560310; // A4 width in EMU
  final hCy = (pageW * _pngSize(header, 20) / _pngSize(header, 16)).round();
  final fCy = (pageW * _pngSize(footer, 20) / _pngSize(footer, 16)).round();

  final b = StringBuffer();

  // 1 cover
  b.write(_heading('TECHNO-COMMERCIAL PROPOSAL'));
  b.write(_para(q.title.toUpperCase(), bold: true, size: 30, color: _navy, before: 80, after: 60));
  b.write(_para('${trimNum(q.capacityKwp)} kWp ${p.moduleStandard} ${p.systemType} (${p.phaseType}) rooftop solar photovoltaic power plant', size: 20, after: 140));
  b.write(_heading('CLIENT AND SITE INFORMATION'));
  b.write(_kv([
    ('Proposal reference no.', p.quoteNumber),
    ('Date of issue', p.dateLabel),
    ('Prepared for', p.customerName.isEmpty ? '-' : p.customerName),
    ('Mobile number', p.customerMobile.isEmpty ? '-' : p.customerMobile),
    ('Site location / place', p.sitePlace.isEmpty ? '-' : p.sitePlace),
    if (p.usc.isNotEmpty) ('Service connection (USC) no.', p.usc),
    ('Plant title', q.title),
    ('Consumer category', '${p.consumerCategory} (${p.phaseType})'),
    ('Proposed system capacity', '${q.capacityKwp.toStringAsFixed(2)} kWp (${p.panelCount} x ${p.panelWp}Wp ${p.moduleStandard})'),
    if (p.preparedBy.isNotEmpty) ('Prepared by', '${p.preparedBy}${p.preparedByRole.isEmpty ? '' : ', ${p.preparedByRole}'}${p.preparedByMobile.isEmpty ? '' : ' (${p.preparedByMobile})'}'),
  ]));
  b.write(_heading('EXECUTIVE FINANCIAL SNAPSHOT'));
  b.write(_kv([
    ('Gross turnkey cost', inr(q.grossCost)),
    ('PM Surya Ghar subsidy', q.subsidy > 0 ? '- ${inr(q.subsidy)}' : 'Not applicable'),
    ('Net payable amount', inr(q.netPayable)),
    ('Estimated payback period', q.payback == null ? '-' : '${fmt1(q.payback!)} years'),
    ('Generation per year', '${groupIndian(q.annualGen)} kWh'),
    ('First-year saving', inr(q.annualSavings)),
    ('25-year saving', inr(q.est.lifetimeSaving)),
  ]));
  b.write(_para('Submitted by: Genesis Poweronics India Private Limited (Gensolar), rooftop solar EPC.', bold: true, size: 17, color: _navy, before: 120));

  // 2 about
  b.write(_heading('ABOUT GENSOLAR', pageBreakBefore: true));
  b.write(_para(
      'Gensolar, from Genesis Poweronics India Private Limited (Genesis Group), delivers rooftop and commercial solar PV power plants in Telangana, Andhra Pradesh and across India. We supply ALMM-listed DCR and Non-DCR modules and handle DISCOM net-metering and PM Surya Ghar subsidy paperwork from start to finish.',
      size: 19, before: 80, after: 140));
  b.write(_heading('CORE ENGINEERING STRENGTHS'));
  for (final s in [
    'End-to-end DISCOM net-metering liaison and national portal subsidy processing.',
    'ALMM-listed solar PV modules with 25-year linear power warranty.',
    '6x8 south-facing, wind-tested hot-dip galvanized mounting structures, laid out to avoid shading.',
    'Wi-Fi inverter cloud monitoring (SolisCloud, Solarman, Growatt, Sungrow, GoodWe and others) with live O&M alerts.',
    'Dedicated post-commissioning operations and maintenance team.',
  ]) {
    b.write(_bullet(s));
  }
  b.write(_heading('QUALITY AND SAFETY'));
  b.write(_para(
      'All installations follow IEC 61215, IEC 61730, IS 14286, CEA technical standards for grid connectivity and DISCOM net-metering safety rules, with AC and DC surge protection, chemical earthing and a lightning arrestor.',
      size: 19, before: 60));

  // 3 roadmap + price
  b.write(_heading('MISSION AND VISION', pageBreakBefore: true));
  b.write(_para(
      'Mission: to speed up clean-energy adoption with reliable engineering, transparent pricing and 25-year performance peace of mind.\nVision: clean, affordable, self-reliant rooftop solar for every home and business.',
      size: 18, before: 60, after: 100));
  b.write(_heading('5-STEP SOLAR EXECUTION PROCESS'));
  b.write(_table(['1. Site survey', '2. Design', '3. Material supply', '4. Installation', '5. Net-meter and subsidy'], const [], head: _green, size: 16));
  b.write(_heading('COMMERCIAL PRICE SCHEDULE (TURNKEY EPC)'));
  b.write(_table(
    ['Description', 'Capacity', 'Rate / kW', 'Amount (INR)'],
    [
      ['${q.title} (${p.moduleStandard}, ${p.systemType}, ${p.phaseType})', '${q.capacityKwp.toStringAsFixed(2)} kWp', inr(p.ratePerKw), inr(q.basicCost)],
      ['GST @ ${trimNum(p.gstPercent)}%', '-', '${trimNum(p.gstPercent)}%', inr(q.gstAmount)],
      ['Gross turnkey project value (incl. GST)', '-', '-', inr(q.grossCost)],
      ['Less: PM Surya Ghar subsidy (direct bank transfer)', p.consumerCategory, p.moduleStandard, q.subsidy > 0 ? '- ${inr(q.subsidy)}' : 'Not applicable'],
      ['EFFECTIVE NET CUSTOMER INVESTMENT', '-', '-', inr(q.netPayable)],
    ],
    shares: [4, 1, 1, 2],
  ));

  // 4 terms + annexure A
  b.write(_heading('COMMERCIAL TERMS AND VALIDITY', pageBreakBefore: true));
  for (final s in [
    'Proposal validity: 15 calendar days from the date of issue (${p.dateLabel}).',
    'GST: ${trimNum(p.gstPercent)}% composite GST is applied as per the solar EPC notification.',
    'Government subsidy: paid directly to the customer bank account through the PM Surya Ghar national portal after net-meter commissioning. Eligibility is for residential DCR systems.',
    'DISCOM fees: statutory application fees and bi-directional meter charges are included as per the package scope.',
  ]) {
    b.write(_bullet(s));
  }
  b.write(_heading('PAYMENT DETAILS'));
  b.write(_kv([
    ('Payable to', 'Genesis Poweronics India Private Limited'),
    ('Payment reference', '${p.quoteNumber} / ${p.customerName.isEmpty ? 'Customer' : p.customerName}'),
    ('Bank account details', 'Shared in writing with the order confirmation'),
  ]));
  b.write(_heading('ANNEXURE A - TECHNICAL DESIGN SUMMARY'));
  b.write(_kv([
    ('Plant name / title', q.title),
    ('Site location', p.sitePlace.isEmpty ? '-' : p.sitePlace),
    ('Solar PV array rating', '${q.capacityKwp.toStringAsFixed(2)} kWp (${p.panelCount} x ${p.panelWp}Wp)'),
    ('Module technology', '${p.moduleStandard} ALMM Mono PERC / N-Type TOPCon Bifacial'),
    ('Mounting structure', '6x8 south-facing galvanized elevated structure (15 to 18 degree tilt)'),
    ('Estimated annual generation', '${groupIndian(q.annualGen)} kWh / year (${q.dailyGen.toStringAsFixed(1)} kWh/day average)'),
    ('Customer average monthly use', '${groupIndian(p.monthlyUnits)} kWh at Rs. ${trimNum(p.tariff)} per unit'),
  ]));

  // 5 annexures B, C
  b.write(_heading('ANNEXURE B - GRID INTERCONNECTION AND NET-METERING', pageBreakBefore: true));
  b.write(_para(
      '1. Anti-islanding: the inverter isolates within 2 seconds during a grid outage (IEEE 1547 / IEC 62116).\n'
      '2. Power quality: total harmonic distortion below 3%, power factor above 0.99.\n'
      '3. Bi-directional metering: a DISCOM-tested smart net meter records import and export units for monthly net billing.\n'
      '4. Remote telemetry: the Wi-Fi / 4G data logger connects to the Gensolar live monitoring app.',
      size: 18, before: 60, after: 120));
  b.write(_heading('ANNEXURE C - STRUCTURAL AND ELECTRICAL SAFETY CHECKLIST'));
  b.write(_table(['Safety parameter', 'Engineering specification', 'Standard'], [
    ['Wind speed tolerance', 'Up to 150 km/h, hot-dip GI structure', 'IS 875 Part 3'],
    ['DC surge protection', 'Type-II 1000V DC SPD with string fuse', 'IEC 61643-31'],
    ['AC surge protection', 'Type-II AC SPD with MCB / RCCB isolator', 'IS/IEC 60947'],
    ['Earthing resistance', 'Below 2 ohms, triple chemical copper earthing', 'IS 3043'],
    ['Lightning protection', 'Copper spike / ESE arrestor with independent pit', 'IEC 62305'],
    ['Roof waterproofing', 'Chemical anchoring with waterproof sealant', 'Zero-leak EPC'],
  ], shares: [3, 5, 2]));

  // 6 payments + timeline
  b.write(_heading('PAYMENT MILESTONES', pageBreakBefore: true));
  b.write(_table(['Stage', 'Milestone description', '% share', 'Amount (INR)'], [
    for (final s in q.stages) [s.stage, s.description, '${s.pct}%', inr(s.amount)],
  ], shares: [1, 5, 1, 2]));
  b.write(_heading('EXECUTION TIMELINE (15 TO 21 WORKING DAYS)'));
  b.write(_table(['Day window', 'Activity', 'Responsibility'], [
    ['Day 1 - 3', 'Final site survey, shadow audit and DISCOM feasibility application', 'Gensolar engineering'],
    ['Day 4 - 7', 'Material dispatch (panels, inverter, GI structure, ACDB / DCDB)', 'Gensolar logistics'],
    ['Day 8 - 12', 'Structure erection, module mounting, DC / AC wiring and earthing', 'Gensolar site team'],
    ['Day 13 - 17', 'DISCOM inspection, bi-directional meter installation and sync', 'Gensolar liaison'],
    ['Day 18 - 21', 'App onboarding, commissioning report and subsidy claim', 'Gensolar and customer'],
  ], shares: [2, 6, 3], head: _green));

  // 7 BOM
  b.write(_heading('BILL OF MATERIALS - ${q.title.toUpperCase()}', pageBreakBefore: true));
  b.write(_table(
    ['Sl.', 'Component', 'Technical specification', 'Make / brand', 'Qty'],
    [for (final i in q.bom) ['${i.slNo}', i.component, i.specification, i.make, i.qty]],
    shares: [1, 4, 7, 3, 2],
    size: 15,
  ));

  // 8 generation: month-wise, then year-wise below it
  b.write(_heading('MONTH-WISE SOLAR GENERATION AND USAGE (kWh)', pageBreakBefore: true));
  final maxM = q.monthly.fold<double>(100, (m, e) => math.max(m, math.max(e.solarKwh, e.usageKwh)));
  b.write(_legend());
  b.write(_barTable([for (final m in q.monthly) (m.label, m.solarKwh, m.usageKwh)], maxM, rowTwips: 230));
  b.write(_para('', after: 60, size: 8));
  b.write(_heading('YEAR-WISE GENERATION AND USAGE (25-YEAR LIFE)'));
  final maxY = q.yearly.fold<double>(100, (m, e) => math.max(m, math.max(e.solarKwh, e.usageKwh)));
  b.write(_legend());
  b.write(_barTable([for (final y in q.yearly) ('Year ${y.year}', y.solarKwh, y.usageKwh)], maxY, rowTwips: 190, fontSize: 13));
  b.write(_para(
      '25-year saving: ${inr(q.est.lifetimeSaving)} (tariff rising ${trimNum(p.escalationPct)}% a year, panel output falling ${trimNum(p.degradationPct)}% a year). Figures are estimates and depend on weather and actual use.',
      size: 15, color: _muted, before: 80));

  // 9 scope
  b.write(_heading('GENSOLAR EPC SCOPE OF WORK', pageBreakBefore: true));
  for (final s in [
    'Detailed engineering design, shadow-free 6x8 south-tilt layout and single-line diagram (SLD).',
    'Supply of ALMM solar modules, grid-tie inverter, hot-dip GI structure, ACDB, DCDB, cables and protection.',
    'Complete roof mechanical erection with chemical anchor fasteners and weatherproof sealing.',
    'AC / DC wiring in UV-stabilized PVC conduits, earthing pits and lightning arrestor installation.',
    'DISCOM feasibility approval, bi-directional net-meter installation and PM Surya Ghar portal registration.',
    'Testing, synchronization, customer training and live mobile-app monitoring setup.',
  ]) {
    b.write(_bullet(s));
  }
  b.write(_heading('CUSTOMER SCOPE'));
  for (final s in [
    'Give shadow-free roof access, safe material storage space, and water and power during installation.',
    'Provide KYC documents (electricity bill / USC number, Aadhaar, cancelled cheque) for the DISCOM and subsidy portal.',
    'Keep Wi-Fi internet available near the inverter for continuous cloud monitoring.',
  ]) {
    b.write(_bullet(s));
  }

  // 10 warranty + acceptance
  b.write(_heading('WARRANTY COVERAGE', pageBreakBefore: true));
  b.write(_table(['Equipment / service', 'Warranty duration', 'Coverage terms'], [
    ['Solar PV modules', '25 years performance / 12 years product', 'Linear output of at least 84.8% at year 25'],
    ['Grid-tie solar inverter', '5 to 10 years manufacturer warranty', 'Repair or replacement as per OEM terms'],
    ['Mounting structure (GI)', '10 years structural anti-corrosion', 'Hot-dip galvanized, 80+ micron coating'],
    ['EPC workmanship and CMC', '5 years comprehensive maintenance', 'Periodic support as per package'],
  ], shares: [3, 4, 4]));
  b.write(_heading('ACCEPTANCE AND AUTHORIZATION'));
  b.write(_para(
      'We accept the techno-commercial proposal (${p.quoteNumber}) for ${q.title} at ${p.sitePlace.isEmpty ? 'the site' : p.sitePlace} and authorize Genesis Poweronics India Private Limited (Gensolar) to proceed with engineering, supply and DISCOM net-metering.',
      size: 18, before: 60, after: 400));
  b.write(_table(
    ['FOR GENSOLAR', 'CUSTOMER ACCEPTANCE'],
    [
      ['\n\n\n${p.preparedBy.isEmpty ? 'Authorized signatory' : '${p.preparedBy}${p.preparedByRole.isEmpty ? '' : ', ${p.preparedByRole}'}'}',
        '\n\n\n${p.customerName}${p.customerMobile.isEmpty ? '' : ' (${p.customerMobile})'}\nSignature and date'],
    ],
    shares: [1, 1],
  ));

  final headerLine = q.headline;
  final documentXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document $_ns><w:body>${b.toString()}'
      '<w:sectPr><w:headerReference w:type="default" r:id="rIdH"/><w:footerReference w:type="default" r:id="rIdF"/>'
      '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1560" w:right="864" w:bottom="2350" w:left="864" w:header="0" w:footer="0" w:gutter="0"/></w:sectPr>'
      '</w:body></w:document>';

  String field(String instr) =>
      '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> $instr </w:instrText></w:r>'
      '<w:r><w:fldChar w:fldCharType="separate"/></w:r>${_run('1', size: 15, color: _muted)}<w:r><w:fldChar w:fldCharType="end"/></w:r>';

  final headerXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:hdr $_ns>${_imageXml(1, 1, 'Letterhead header', pageW, hCy)}'
      '<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="4" w:space="2" w:color="$_border"/></w:pBdr>'
      '<w:tabs><w:tab w:val="right" w:pos="$_textWidth"/></w:tabs><w:spacing w:before="60" w:after="60"/></w:pPr>'
      '${_run(headerLine, bold: true, size: 17, color: _navy)}<w:r><w:tab/></w:r>'
      '${_run('Ref: ${p.quoteNumber}  |  Page ', size: 15, color: _muted)}${field('PAGE')}${_run(' of ', size: 15, color: _muted)}${field('NUMPAGES')}</w:p></w:hdr>';

  final footerXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:ftr $_ns>${_imageXml(1, 2, 'Letterhead footer', pageW, fCy)}</w:ftr>';

  const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri" w:eastAsia="Calibri"/><w:sz w:val="19"/><w:szCs w:val="19"/><w:lang w:val="en-IN"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="80" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style></w:styles>';

  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>'
      '<Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>'
      '</Types>';

  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';

  const docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rIdS" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rIdH" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>'
      '<Relationship Id="rIdF" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>'
      '</Relationships>';

  String imgRels(String file) => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/$file"/>'
      '</Relationships>';

  final archive = Archive();
  void addText(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  void addBin(String name, Uint8List bytes) => archive.addFile(ArchiveFile(name, bytes.length, bytes));

  addText('[Content_Types].xml', contentTypes);
  addText('_rels/.rels', rels);
  addText('word/document.xml', documentXml);
  addText('word/styles.xml', stylesXml);
  addText('word/header1.xml', headerXml);
  addText('word/footer1.xml', footerXml);
  addText('word/_rels/document.xml.rels', docRels);
  addText('word/_rels/header1.xml.rels', imgRels('letterhead-header.png'));
  addText('word/_rels/footer1.xml.rels', imgRels('letterhead-footer.png'));
  addBin('word/media/letterhead-header.png', header);
  addBin('word/media/letterhead-footer.png', footer);

  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded ?? const <int>[]);
}
