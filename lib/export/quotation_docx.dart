import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../core/calc.dart';
import '../core/quotation.dart';

const _green = '0E6B4E';
const _gold = 'FACC15';
const _ink = '0F172A';
const _slate = '1E293B';
const _grayLabel = '64748B';
const _border = 'CBD5E1';
const _cellShade = 'F4F7F9';
const _zebra = 'F8FAFC';
const _bankFill = 'F0FDF4';
const _sigInk = '0F2D6B';
const _stampInk = '164E96';
const int _textWidth = 10178; // A4 width 11906 minus two 864 margins (twips)

const _ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';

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

String _esc(String s) => s
    .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _run(String text, {bool bold = false, bool italic = false, int size = 17, String color = _slate, String? font}) =>
    '<w:r><w:rPr>'
    '${font != null ? '<w:rFonts w:ascii="$font" w:hAnsi="$font"/>' : ''}'
    '${bold ? '<w:b/>' : ''}${italic ? '<w:i/>' : ''}'
    '<w:color w:val="$color"/><w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr>'
    '<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';

String _para(
  String text, {
  bool bold = false,
  bool italic = false,
  int size = 17,
  String color = _slate,
  String align = 'left',
  int before = 0,
  int after = 65,
  bool pageBreakBefore = false,
  String? fill,
  int indent = 0,
  String? font,
}) {
  final lines = text.split('\n');
  final runs = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) runs.write('<w:r><w:br/></w:r>');
    runs.write(_run(lines[i], bold: bold, italic: italic, size: size, color: color, font: font));
  }
  return '<w:p><w:pPr>${pageBreakBefore ? '<w:pageBreakBefore/>' : ''}'
      '${fill != null ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>' : ''}'
      '<w:spacing w:before="$before" w:after="$after"/>'
      '${indent > 0 ? '<w:ind w:left="$indent"/>' : ''}<w:jc w:val="$align"/></w:pPr>$runs</w:p>';
}

String _greenBar(String text, {bool pageBreakBefore = false}) => _para(
      ' $text',
      bold: true,
      size: 18,
      color: 'FFFFFF',
      fill: _green,
      before: 90,
      after: 65,
      pageBreakBefore: pageBreakBefore,
    );

String _bullet(String text, {String marker = '•  ', int left = 300, int size = 16, bool pageBreakBefore = false}) =>
    '<w:p><w:pPr>${pageBreakBefore ? '<w:pageBreakBefore/>' : ''}<w:spacing w:before="0" w:after="45"/><w:ind w:left="$left" w:hanging="180"/></w:pPr>'
    '${_run(marker, bold: true, size: size, color: _ink)}${_run(text, size: size, color: _slate)}</w:p>';

String _tc(String inner, int width, {String? fill}) =>
    '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>'
    '${fill != null ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>' : ''}'
    '<w:tcMar><w:top w:w="55" w:type="dxa"/><w:left w:w="85" w:type="dxa"/>'
    '<w:bottom w:w="55" w:type="dxa"/><w:right w:w="85" w:type="dxa"/></w:tcMar></w:tcPr>$inner</w:tc>';

String _tblWrap(String rowsXml) =>
    '<w:tbl><w:tblPr><w:tblW w:w="$_textWidth" w:type="dxa"/>'
    '<w:tblBorders>'
    '<w:top w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
    '<w:left w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
    '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
    '<w:right w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
    '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
    '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
    '</w:tblBorders></w:tblPr>$rowsXml</w:tbl>';

String _kvTable(List<List<String>> rows) {
  const c1 = 3360;
  const c2 = _textWidth - c1;
  final b = StringBuffer();
  for (final r in rows) {
    b.write('<w:tr>');
    b.write(_tc(_para(r[0], bold: true, size: 16, color: _ink, after: 0), c1, fill: _cellShade));
    b.write(_tc(_para(r[1], size: 16, color: _slate, after: 0), c2));
    b.write('</w:tr>');
  }
  return _tblWrap(b.toString());
}

String _table(List<String> headers, List<List<String>> rows, {required List<int> shares, int fontSize = 15, Set<int> rightCols = const {}, Set<int> centerCols = const {}, bool zebra = false}) {
  final total = shares.fold<int>(0, (a, s) => a + s);
  final widths = [for (final s in shares) (_textWidth * s / total).round()];
  final b = StringBuffer();
  b.write('<w:tr>');
  for (var i = 0; i < headers.length; i++) {
    final al = centerCols.contains(i) ? 'center' : (rightCols.contains(i) ? 'right' : 'left');
    b.write(_tc(_para(headers[i], bold: true, size: fontSize, color: 'FFFFFF', align: al, after: 0), widths[i], fill: _green));
  }
  b.write('</w:tr>');
  for (var rIdx = 0; rIdx < rows.length; rIdx++) {
    final r = rows[rIdx];
    final rowFill = (zebra && rIdx.isOdd) ? _zebra : null;
    b.write('<w:tr>');
    for (var i = 0; i < r.length; i++) {
      final al = centerCols.contains(i) ? 'center' : (rightCols.contains(i) ? 'right' : 'left');
      final isKeyCol = zebra && (i == 0 || i == 1);
      b.write(_tc(_para(r[i], bold: isKeyCol, size: fontSize, color: _slate, align: al, after: 0), widths[i], fill: rowFill));
    }
    b.write('</w:tr>');
  }
  return _tblWrap(b.toString());
}

String _signatureTable(String repName, String custName) {
  const c1 = 3360;
  const c2 = 4418;
  const c3 = _textWidth - c1 - c2;
  final b = StringBuffer();
  b.write('<w:tr>');
  b.write(_tc(_para('For GENESIS POWERONICS INDIA PVT. LTD.', bold: true, size: 16, color: _ink, after: 0), c1, fill: _cellShade));
  b.write(_tc(
    _para(repName, bold: true, italic: true, size: 28, color: _sigInk, font: 'Georgia', after: 20) +
        _para('$repName — Authorized Signatory (GENSOLAR)', size: 14, color: _grayLabel, after: 0),
    c2,
  ));
  b.write(_tc(
    _para('GENESIS POWERONICS\nGENSOLAR\nAUTHORIZED SEAL\nHYDERABAD', bold: true, size: 13, color: _stampInk, align: 'center', after: 0),
    c3,
    fill: _bankFill,
  ));
  b.write('</w:tr>');
  b.write('<w:tr>');
  b.write(_tc(_para('Client acceptance and approval', bold: true, size: 16, color: _ink, after: 0), c1, fill: _cellShade));
  b.write(_tc(
    _para('Client Name: $custName', size: 15, color: _slate, after: 30) +
        _para('Signature and Date: ______________________________', size: 15, color: _slate, after: 0),
    c2 + c3,
  ));
  b.write('</w:tr>');
  return _tblWrap(b.toString());
}

(int, int) _pngSize(Uint8List b) {
  if (b.length >= 24 && b[0] == 137 && b[1] == 80) {
    final bd = ByteData.sublistView(b);
    return (bd.getUint32(16), bd.getUint32(20));
  }
  return (1600, 220);
}

String _imageXml(int relIdx, int docId, String name, int cx, int cy) =>
    '<w:p><w:pPr><w:spacing w:before="0" w:after="0"/><w:jc w:val="center"/></w:pPr>'
    '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
    '<wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$docId" name="$name"/>'
    '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
    '<pic:pic><pic:nvPicPr><pic:cNvPr id="$docId" name="$name"/><pic:cNvPicPr/></pic:nvPicPr>'
    '<pic:blipFill><a:blip r:embed="rId$relIdx"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
    '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
    '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';

String _dateDmy(String raw) {
  if (raw.trim().isNotEmpty) return raw.trim();
  final d = DateTime.now();
  return '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
}

String _validUntil() {
  final d = DateTime.now().add(const Duration(days: 21));
  return '${d.day.toString().padLeft(2, '0')} ${kMonthShort[d.month - 1]} ${d.year} (21 days from the date of issue)';
}

/// Builds the Word (.docx) file matching either the 7-page Full DPR or 5-page Quick Proposal.
Uint8List buildQuotationDocx(
  Quotation q, {
  required Uint8List header,
  required Uint8List footer,
}) {
  final p = q.i;
  final isQuick = p.quickProposal;
  final kwInt = math.max(1, q.capacityKwp.round());
  final kwStr = '$kwInt';
  final stdUpper = p.moduleStandard.toUpperCase().contains('NON') ? 'NON-DCR' : 'DCR';
  final stdNice = stdUpper == 'NON-DCR' ? 'Non-DCR' : 'DCR';
  final sysUpper = p.systemType.toUpperCase();
  final custName = p.customerName.trim().isEmpty ? 'Valued Solar Customer' : p.customerName.trim();
  final custMobile = p.customerMobile.trim().isEmpty ? 'Not Provided' : p.customerMobile.trim();
  final siteAddr = p.sitePlace.trim().isEmpty ? 'Hyderabad' : p.sitePlace.trim();
  final projectSizeLabel = '$kwStr KW $stdUpper $sysUpper ROOFTOP SOLAR';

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

  final body = StringBuffer();

  // =========================================================================
  // PAGE 1 — COVER PAGE
  // =========================================================================
  body.write(_para(isQuick ? 'PROPOSAL' : 'DPR', bold: true, size: 52, color: _green, align: 'center', before: 560, after: 80));
  if (!isQuick) {
    body.write(_para('(Detailed Project Report)', bold: true, size: 24, color: _green, align: 'center', after: 280));
  } else {
    body.write(_para('', after: 220));
  }
  body.write(_kvTable([
    ['PROJECT NAME', projectName],
    ['PROJECT SIZE', projectSizeLabel],
    ['CUSTOMER NAME', custName],
    ['MOBILE NUMBER', custMobile],
    ['ADDRESS', siteAddr],
    ['DATE', dateStr],
  ]));

  // =========================================================================
  // PAGE 2 — PROPOSAL DETAILS & ABOUT GEN SOLAR
  // =========================================================================
  if (isQuick) {
    body.write(_greenBar('PROPOSAL', pageBreakBefore: true));
  } else {
    body.write(_para(' 25 YEARS OF GENESIS POWERONICS EXCELLENCE | SOLAR PV PROPOSAL', bold: true, size: 14, color: _gold, fill: _green, pageBreakBefore: true, after: 0));
    body.write(_para(' DETAILED PROJECT REPORT', bold: true, size: 26, color: 'FFFFFF', fill: _green, after: 90));
  }
  body.write(_greenBar('PROPOSAL DETAILS'));
  body.write(_kvTable([
    ['Consumer category and phase', '${p.consumerCategory}, ${p.phaseType}'],
    ['Estimated roof footprint', '~$roofSqft sq. Ft'],
    ['Offer valid until', validStr],
  ]));
  body.write(_greenBar('ABOUT GEN SOLAR - GO SOLAR. GO SMART. GO GEN SOLAR.'));
  body.write(_para('Go Solar. Go Smart. Go Gen Solar', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para("At Gen Solar, we believe clean energy should be simple, affordable, and within everyone's reach. Our mission is to make solar power not just a choice, but the smart choice for homes and businesses everywhere. Gen Solar is powered by the strong legacy of Genesis Poweronics, a trusted name in energy solutions for over 25 years.", size: 16, indent: 200));
  body.write(_para('A Legacy of Power, A Vision for Change', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para('For more than two decades, Genesis Poweronics has delivered reliable power solutions across India. Over time, the company expanded into IT, real estate, and wellness, always guided by innovation, quality, and trust. That deep expertise in energy naturally inspired the next big step: a cleaner, brighter future. This vision gave birth to Gen Solar, a Genesis Poweronics venture dedicated to making solar energy the way forward.', size: 16, indent: 200));
  body.write(_para('Our Solar Solutions', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para('We provide end-to-end solar energy systems, tailored to your needs:', size: 16));
  body.write(_bullet('Expert consultation and system design'));
  body.write(_bullet('Quality procurement and hassle-free installation'));
  body.write(_bullet('Reliable after-sales service and long-term support'));
  body.write(_para('Every Project Is:', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_bullet('Built with Tier 1 global components for maximum efficiency and durability'));
  body.write(_bullet('Managed by our in-house specialists to ensure accountability and excellence'));
  body.write(_bullet('Backed by 24x7 customer support, giving you peace of mind for years to come'));
  body.write(_para('Gen Solar The Value We Deliver', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para('Choosing Gen Solar is not just about going green. It is also about creating a long-term financial asset. With our systems, you can:', size: 16));
  body.write(_bullet('Earn over 30% ROI annually'));
  body.write(_bullet('Break even in just 3 to 4 years'));
  body.write(_bullet('Keep saving for decades ahead'));
  body.write(_para('And with our flexible financing and zero-cost EMI options, solar becomes affordable from day one.', size: 16));
  body.write(_para('Gen Solar Smart Technology, Better Service', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para('Our solar systems come with intelligent monitoring tools so you can track your energy generation, usage, and savings in real time. With the upcoming Gen Solar mobile app, you will have full control of your system anytime, anywhere. We are also backed by a pan-India service network, with issues typically resolved within 24 to 48 hours, because your peace of mind matters to us.', size: 16, indent: 200));
  body.write(_para('Our Mission', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para("To accelerate India's clean energy transition by delivering reliable, transparent, high-efficiency solar power systems backed by engineering integrity and lifetime support.", size: 16, indent: 200));
  body.write(_para('Our Vision', bold: true, size: 17, color: _green, before: 70, after: 30));
  body.write(_para('To empower every Indian home, business and institution with energy independence through world-class solar technology, honest pricing and trusted 25-year performance.', size: 16, indent: 200));

  // =========================================================================
  // PAGE 3 — BOTH MODES: STEPS TO GO SOLAR + PRICE SCHEDULE + NOTES + TERMS + BANK DETAILS
  // =========================================================================
  body.write(_para('STEPS TO GO SOLAR', bold: true, size: 17, color: _green, pageBreakBefore: true, after: 40));
  body.write(_para('1. Site Survey  ->  2. Custom Engineering  ->  3. DISCOM Approval  ->  4. Turnkey Installation  ->  5. Net Metering & Subsidy DBT', size: 15, color: _slate, after: 70));
  body.write(_greenBar('COMMERCIAL PRICE SCHEDULE (INR)'));
  body.write(_table(
    const ['Description', 'Amount (INR)'],
    [
      ['System Size', '$kwStr KW'],
      ['Basic system price (supply, installation and commissioning)', rs(q.basicCost)],
      ['Composite GST (${p.gstPercent.toStringAsFixed(1)}%)', '+ ${rs(q.gstAmount)}'],
      ['Total contract value (inclusive of GST)', rs(q.grossCost)],
      ['Less: PM Surya Ghar central subsidy (direct DBT to customer)', q.subsidy > 0 ? '- ${rs(q.subsidy)}' : 'Rs. 0 (Not Applicable)'],
      ['EFFECTIVE NET CUSTOMER INVESTMENT', rs(q.netPayable)],
    ],
    shares: const [3, 1],
    rightCols: const {1},
    fontSize: 16,
  ));
  body.write(_para('Important Pricing and PM Surya Ghar Subsidy Notes', bold: true, size: 16, color: _green, before: 80, after: 30));
  body.write(_bullet('PM Surya Ghar subsidy (residential DCR): Rs. 30,000 (1 kW), Rs. 60,000 (2 kW), Rs. 78,000 fixed (3 kW and above); RWA society: Rs. 18,000 per kW.', marker: '-  ', left: 260, size: 15));
  body.write(_bullet('The subsidy is credited directly to the customer bank account by DBT after the DISCOM commissioning inspection.', marker: '-  ', left: 260, size: 15));
  body.write(_greenBar('TERMS & CONDITIONS'));
  for (final b in _kPage3TermsBullets) {
    body.write(_bullet(b, left: 260, size: 15));
  }
  body.write(_para(_kPage3BankLine, bold: true, size: 15, color: _ink, fill: isQuick ? _bankFill : null, before: 50, after: 70));

  if (!isQuick) {
    body.write(_greenBar('ANNEXURE A - SOLAR PV MODULES'));
    body.write(_kvTable([
      ['Manufacturer / make', 'WAAREE / PREMIER'],
      ['Rated WP', '${p.panelWp} Wp $stdNice bifacial'],
      ['Quantity', '${p.panelCount}'],
      ['Product warranty', '12 years manufacturer warranty'],
      ['Performance warranty', '30 years linear output (<=2% in year 1, <0.45% per year thereafter)'],
    ]));

    // =========================================================================
    // PAGE 4 OF 7 — ANNEXURE B, ANNEXURE C & CRISP BORDERED BOM TABLE
    // =========================================================================
    body.write(_greenBar('ANNEXURE B - SOLAR INVERTER DETAILS', pageBreakBefore: true));
    body.write(_kvTable([
      ['Manufacturer / make', 'Polycab / Solis'],
      ['Quantity', '1 unit'],
      ['AC capacity rating', '$kwStr kW (${p.systemType})'],
      ['Phase', p.phaseType],
      ['Monitoring', 'Wi-Fi cloud monitoring app'],
      ['Warranty', '8 years standard manufacturer warranty'],
    ]));
    body.write(_greenBar('ANNEXURE C - MODULE MOUNTING STRUCTURE (MMS)'));
    body.write(_kvTable([
      ['Structure type', 'Flat roof - regular (6x8 south-north elevated)'],
      ['Orientation and tilt angle', 'True south facing, 15 degrees (site-adapted)'],
      ['Wind speed resistance', 'Up to 150 kmph'],
      ['Lower end clearance', '100 mm standard / 6 ft south - 8 ft north (elevated)'],
      ['Material', 'Hot-dip galvanized iron (HDGI) structure'],
      ['Structural warranty', '5 years warranty'],
    ]));
    body.write(_greenBar('BILL OF MATERIALS (BOM) - BALANCE OF SYSTEM'));
    body.write(_para('The modules, the inverter and the mounting structure are described in Annexures A, B and C.', size: 15, color: _grayLabel, after: 45));
    body.write(_table(
      const ['S.No', 'Component', 'Specification', 'Make', 'Qty'],
      [for (final b in q.bom) ['${b.slNo}', b.component, b.specification, b.make, b.qty]],
      shares: const [8, 19, 41, 13, 19],
      centerCols: const {0},
      zebra: true,
      fontSize: 15,
    ));

    // =========================================================================
    // PAGE 5 OF 7 — ESTIMATED ENERGY GENERATION (MONTH + YEAR) & PAYMENT TERMS
    // =========================================================================
    body.write(_para('Estimated Energy Generation', bold: true, size: 20, color: _green, pageBreakBefore: true, after: 40));
    body.write(_para('Key Energy Generation Estimates', bold: true, size: 17, color: _ink, after: 30));
    body.write(_bullet('Average Daily Generation per KW: ~4 units (kWh)  (Plant Avg: $dailyAvg kWh/day)', size: 15));
    body.write(_bullet('Average Monthly Generation per KW: ~120 units (kWh)  (Plant Avg: ${groupIndian(monthlyAvg)} kWh/mo)', size: 15));
    body.write(_para('Month-wise electricity usage vs. estimated solar generation (kWh)', bold: true, size: 16, color: _ink, before: 60, after: 35));
    body.write(_table(
      const ['Month', 'Grid Usage (kWh)', 'Solar Generation (kWh)'],
      [for (final m in q.monthly) [m.label, groupIndian(m.usageKwh.round()), groupIndian(m.solarKwh.round())]],
      shares: const [1, 1, 1],
      rightCols: const {1, 2},
      zebra: true,
      fontSize: 14,
    ));
    body.write(_para('Year-wise solar generation vs. annual grid usage (years 1-25)', bold: true, size: 16, color: _ink, before: 80, after: 35));
    body.write(_table(
      const ['Year', 'Solar Generation (kWh)', 'Annual Grid Usage (kWh)'],
      [for (final yItem in q.yearly) ['Year ${yItem.year}', groupIndian(yItem.solarKwh.round()), groupIndian(yItem.usageKwh.round())]],
      shares: const [1, 1, 1],
      rightCols: const {1, 2},
      zebra: true,
      fontSize: 13,
    ));
    body.write(_greenBar('PAYMENT TERMS AND PROJECT EXECUTION TIMELINE'));
    body.write(_table(
      const ['Milestone', 'Payment %', 'Amount (INR)'],
      [for (final st in q.stages) ['${st.stage} - ${st.description}', '${st.pct}%', rs(st.amount)]],
      shares: const [3, 1, 1],
      rightCols: const {1, 2},
      fontSize: 15,
    ));
    body.write(_para('Note: Payments are to be made as per project milestones. Any additional civil or electrical work (if required) will be charged separately.', size: 14, align: 'center', before: 50, after: 40));
  }

  // =========================================================================
  // PAGE 4 (QUICK) / PAGE 6 (FULL) — SCOPE OF WORK & TERMS & CONDITIONS
  // =========================================================================
  body.write(_greenBar('SCOPE OF WORK', pageBreakBefore: true));
  body.write(_para('A. Handled by Gen Solar (Turnkey EPC)', bold: true, size: 17, color: _green, before: 60, after: 35));
  for (final b in _kScopeGenSolar) {
    body.write(_bullet(b, marker: '-  ', left: 260, size: 15));
  }
  body.write(_para('B. Handled by Client', bold: true, size: 17, color: _green, before: 70, after: 35));
  for (final b in _kScopeClient) {
    body.write(_bullet(b, marker: '-  ', left: 260, size: 15));
  }
  body.write(_greenBar('TERMS & CONDITIONS'));
  body.write(_para('Warranty Details', bold: true, size: 16, color: _green, after: 30));
  body.write(_para('Solar PV Modules:', bold: true, size: 16, color: _ink, after: 25));
  for (final b in _kPage6ModuleSubs) {
    body.write(_bullet(b, left: 400, size: 15));
  }
  for (final b in _kPage6TermsBullets) {
    body.write(_bullet(b, left: 260, size: 15));
  }

  // =========================================================================
  // PAGE 5 (QUICK) / PAGE 7 (FULL) — CLOSING + (PAYMENT TERMS in Quick | SITE IMAGES in Full) + CONTACT & STAMP/SIGN
  // =========================================================================
  for (var idx = 0; idx < _kPage7ClosingBullets.length; idx++) {
    body.write(_bullet(_kPage7ClosingBullets[idx], left: 260, size: 16, pageBreakBefore: idx == 0));
  }
  if (isQuick) {
    body.write(_greenBar('PAYMENT TERMS AND PROJECT EXECUTION TIMELINE'));
    body.write(_table(
      const ['Milestone', 'Payment %', 'Amount (INR)'],
      [for (final st in q.stages) ['${st.stage} - ${st.description}', '${st.pct}%', rs(st.amount)]],
      shares: const [3, 1, 1],
      rightCols: const {1, 2},
      fontSize: 15,
    ));
    body.write(_para('Note: Payments are to be made as per project milestones. Any additional civil or electrical work (if required) will be charged separately.', size: 14, align: 'center', before: 50, after: 60));
  } else {
    body.write(_greenBar('SITE IMAGES - BEFORE & AFTER'));
    body.write(_table(
      const ['BEFORE INSTALLATION (SITE / ROOF)', 'AFTER INSTALLATION (PLANT / MAP LAYOUT)'],
      const [
        ['Existing Rooftop Photo Area', 'Proposed Solar Plant / Roof Map Area'],
      ],
      shares: const [1, 1],
      fontSize: 15,
    ));
  }
  body.write(_greenBar('CONTACT AND NEXT STEPS'));
  body.write(_kvTable([
    ['Project representative', repName],
    ['Mobile number', repPhone],
    ['Manufacturing works', 'Plot No. 21 & 22, Phase - IV, IDA, Jeedimetla, Hyderabad - 500055'],
  ]));
  body.write(_para('', before: 50, after: 20));
  body.write(_signatureTable(repName, custName));

  // Header & Footer with official Gensolar letterhead images
  const pageW = 6462000;
  final (hw, hh) = _pngSize(header);
  final hCy = (pageW * hh / hw).round();
  final (fw, fh) = _pngSize(footer);
  final fCy = (pageW * fh / fw).round();

  String field(String name) =>
      '<w:r><w:rPr><w:color w:val="$_grayLabel"/><w:sz w:val="14"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r>'
      '<w:r><w:rPr><w:color w:val="$_grayLabel"/><w:sz w:val="14"/></w:rPr><w:instrText xml:space="preserve"> $name </w:instrText></w:r>'
      '<w:r><w:rPr><w:color w:val="$_grayLabel"/><w:sz w:val="14"/></w:rPr><w:fldChar w:fldCharType="end"/></w:r>';

  final documentXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document $_ns><w:body>$body'
      '<w:sectPr><w:headerReference w:type="default" r:id="rIdH"/><w:footerReference w:type="default" r:id="rIdF"/>'
      '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1320" w:right="864" w:bottom="1440" w:left="864" w:header="260" w:footer="260" w:gutter="0"/>'
      '</w:sectPr></w:body></w:document>';

  final headerXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:hdr $_ns>${_imageXml(1, 1, 'Letterhead header', pageW, hCy)}'
      '<w:p><w:pPr><w:spacing w:before="40" w:after="40"/><w:jc w:val="right"/></w:pPr>'
      '${_run('Ref: $refNo  |  Page ', size: 14, color: _grayLabel)}${field('PAGE')}${_run(' of ', size: 14, color: _grayLabel)}${field('NUMPAGES')}</w:p></w:hdr>';

  final footerXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:ftr $_ns>${_imageXml(1, 2, 'Letterhead footer', pageW, fCy)}</w:ftr>';

  const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri" w:eastAsia="Calibri"/><w:sz w:val="17"/><w:szCs w:val="17"/><w:lang w:val="en-IN"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="65" w:line="240" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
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
