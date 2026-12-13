import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../core/calc.dart';
import '../core/quotation.dart';

const _navy = '0F2942';
const _green = '047857';
const _amber = 'D97706';
const _orange = 'E65100';
const _slate = '334155';
const _muted = '64748B';
const _border = 'CBD5E1';
const _light = 'F8FAFC';
const _tintGreen = 'ECFDF5';
const _tintAmber = 'FFFBEB';
const int _textWidth = 10178; // A4 width 11906 minus two 864 margins (twips)

const _ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"';

String _esc(String s) => s
    .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _run(String text, {bool bold = false, int size = 18, String color = _slate}) =>
    '<w:r><w:rPr>${bold ? '<w:b/>' : ''}<w:color w:val="$color"/><w:sz w:val="$size"/><w:szCs w:val="$size"/></w:rPr>'
    '<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';

String _para(
  String text, {
  bool bold = false,
  int size = 18,
  String color = _slate,
  String align = 'left',
  int before = 0,
  int after = 75,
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

String _heading(String text, {bool pageBreakBefore = false, String fill = _navy}) =>
    _para(' $text', bold: true, size: 20, color: 'FFFFFF', fill: fill, before: 100, after: 80, pageBreakBefore: pageBreakBefore);

String _bullet(String text) =>
    '<w:p><w:pPr><w:spacing w:before="0" w:after="60"/><w:ind w:left="280" w:hanging="200"/></w:pPr>'
    '${_run('-  ', bold: true, color: _green)}${_run(text, size: 17)}</w:p>';

String _tc(String inner, int width, {String? fill}) =>
    '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>'
    '${fill != null ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>' : ''}'
    '<w:tcMar><w:top w:w="55" w:type="dxa"/><w:left w:w="85" w:type="dxa"/>'
    '<w:bottom w:w="55" w:type="dxa"/><w:right w:w="85" w:type="dxa"/></w:tcMar></w:tcPr>$inner</w:tc>';

String _table(List<String> headers, List<List<String>> rows, {List<int>? shares, String headFill = _navy, int fontSize = 16}) {
  final sh = shares ?? List<int>.filled(headers.length, 1);
  final sum = sh.fold<int>(0, (a, b) => a + b);
  final widths = [for (final s in sh) (_textWidth * s / sum).round()];
  final b = StringBuffer();
  b.write('<w:tbl><w:tblPr><w:tblW w:w="$_textWidth" w:type="dxa"/>'
      '<w:tblBorders>'
      '<w:top w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
      '<w:left w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
      '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
      '<w:right w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
      '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
      '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="$_border"/>'
      '</w:tblBorders></w:tblPr><w:tblGrid>');
  for (final w in widths) {
    b.write('<w:gridCol w:w="$w"/>');
  }
  b.write('</w:tblGrid><w:tr>');
  for (var i = 0; i < headers.length; i++) {
    b.write(_tc(_para(headers[i], bold: true, size: fontSize, color: 'FFFFFF', after: 0), widths[i], fill: headFill));
  }
  b.write('</w:tr>');
  for (var r = 0; r < rows.length; r++) {
    final rowFill = r.isOdd ? _light : null;
    b.write('<w:tr>');
    for (var c = 0; c < rows[r].length; c++) {
      b.write(_tc(_para(rows[r][c], size: fontSize, after: 0), widths[c], fill: rowFill));
    }
    b.write('</w:tr>');
  }
  b.write('</w:tbl>');
  return b.toString();
}

(int, int) _pngSize(Uint8List bytes) {
  if (bytes.length < 24) return (1200, 180);
  final bd = ByteData.sublistView(bytes);
  return (bd.getUint32(16), bd.getUint32(20));
}

String _imageXml(int relIdx, int docId, String name, int cx, int cy) =>
    '<w:p><w:pPr><w:spacing w:before="0" w:after="0"/><w:jc w:val="center"/></w:pPr>'
    '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
    '<wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$docId" name="$name"/>'
    '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
    '<pic:pic><pic:nvPicPr><pic:cNvPr id="$docId" name="$name"/><pic:cNvPicPr/></pic:nvPicPr>'
    '<pic:blipFill><a:blip r:embed="rId$relIdx"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
    '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
    '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';

/// Builds the 7-page Gen Solar QUOTATION Word (.docx) file on the Gensolar letterhead.
Uint8List buildQuotationDocx(Quotation q, {required Uint8List header, required Uint8List footer}) {
  final p = q.i;
  final (hw, hh) = _pngSize(header);
  final (fw, fh) = _pngSize(footer);
  const pageW = 7559040; // full A4 width in EMU
  final hCy = (pageW * hh / (hw == 0 ? 1 : hw)).round();
  final fCy = (pageW * fh / (fw == 0 ? 1 : fw)).round();

  final contactPhone = p.preparedByMobile.isNotEmpty ? p.preparedByMobile : '+91 95333 34645';
  final preparedByLine = p.preparedBy.isEmpty
      ? 'Gen Solar EPC Team'
      : (p.preparedByRole.isEmpty ? p.preparedBy : '${p.preparedBy} (${p.preparedByRole})');

  final b = StringBuffer();

  // =========================================================================
  // PAGE 1: QUOTATION COVER
  // =========================================================================
  b.write(_para('QUOTATION', bold: true, size: 42, color: 'FFFFFF', fill: _navy, align: 'center', before: 140, after: 120));
  b.write(_para('TECHNO-COMMERCIAL ROOFTOP SOLAR PROPOSAL', bold: true, size: 22, color: _amber, align: 'center', after: 180));
  b.write(_para(q.title, bold: true, size: 28, color: _navy, align: 'center', after: 180));
  b.write(_table(
    ['QUOTATION OVERVIEW', 'DETAILS'],
    [
      ['Quotation Reference', p.quoteNumber.isEmpty ? 'GS-QUOTE' : p.quoteNumber],
      ['Date of Issue', p.dateLabel],
      ['Prepared For', p.customerName.isEmpty ? 'Valued Customer' : p.customerName],
      ['Customer Mobile', p.customerMobile.isEmpty ? '-' : p.customerMobile],
      ['Site Location', p.sitePlace.isEmpty ? '-' : p.sitePlace],
      if (p.usc.isNotEmpty) ['USC / Service Number', p.usc],
      ['System Capacity', '${q.capacityKwp.toStringAsFixed(2)} kWp (${p.panelCount} x ${p.panelWp} Wp ${p.moduleStandard})'],
      ['Total Gross Cost (Incl. GST)', inr(q.grossCost)],
      ['PM Surya Ghar Subsidy', q.subsidy > 0 ? '- ${inr(q.subsidy)}' : 'Not Applicable'],
      ['Effective Net Payable', inr(q.netPayable)],
    ],
    shares: [4, 6],
    fontSize: 18,
  ));
  b.write(_para(
    'Genesis Poweronics India Private Limited (Gensolar)  |  Direct Contact: $contactPhone',
    bold: true,
    size: 18,
    color: _green,
    align: 'center',
    before: 240,
    after: 80,
  ));

  // =========================================================================
  // PAGE 2: ABOUT GENSOLAR & COMMERCIAL SUMMARY
  // =========================================================================
  b.write(_heading('1. ABOUT GENESIS POWERONICS INDIA PRIVATE LIMITED (GENSOLAR)', pageBreakBefore: true));
  b.write(_para(
    'Genesis Poweronics India Private Limited (Gensolar) is an MNRE-aligned solar EPC specialist delivering high-efficiency rooftop solar plants across Residential, Commercial, and Industrial segments. We provide end-to-end engineering, ALMM-approved Tier-1 components, DISCOM net-metering liaison, and PM Surya Ghar Muft Bijli Yojana subsidy support for dependable 25-year clean energy savings.',
    size: 18,
    after: 120,
  ));
  b.write(_heading('2. SYSTEM SPECIFICATION & COMMERCIAL OFFER'));
  b.write(_table(
    ['PARAMETER', 'SPECIFICATION / VALUE'],
    [
      ['Consumer Category / System Type', '${p.consumerCategory}  |  ${p.systemType}  |  ${p.phaseType}'],
      ['Solar Array Size', '${q.capacityKwp.toStringAsFixed(2)} kWp (${p.panelCount} Nos x ${p.panelWp} Wp ${p.moduleStandard})'],
      ['Estimated Generation', '${q.dailyGen.toStringAsFixed(1)} kWh/day  |  ${groupIndian(q.monthlyGen)} kWh/month  |  ${groupIndian(q.annualGen)} kWh/year'],
      ['Basic Cost (${inr(p.ratePerKw)} / kW)', inr(q.basicCost)],
      ['GST (${p.gstPercent.toStringAsFixed(1)}%)', inr(q.gstAmount)],
      ['Total Gross Project Cost (Incl. GST)', inr(q.grossCost)],
      ['PM Surya Ghar Central Subsidy', q.subsidy > 0 ? '- ${inr(q.subsidy)} (Direct Bank Credit)' : 'Not Applicable'],
      ['Effective Net Payable', inr(q.netPayable)],
      ['Estimated Year-1 Savings', inr(q.annualSavings)],
      ['Estimated Payback Period', q.payback == null ? '-' : '${fmt1(q.payback!)} Years'],
      ['25-Year Gross Savings', inr(q.est.lifetimeSaving)],
      ['25-Year Net Profit', inr(q.est.lifetimeProfit)],
      ['25-Year CO2 Offset', '${q.est.co2Tonnes.toStringAsFixed(1)} Tonnes (${(q.est.co2Tonnes * 45).round()} Trees Equivalent)'],
    ],
    shares: [4, 6],
    fontSize: 17,
  ));

  // =========================================================================
  // PAGE 3: BILL OF MATERIALS (BOM) & WARRANTIES
  // =========================================================================
  b.write(_heading('3. BILL OF MATERIALS (BOM) & TECHNICAL SPECIFICATIONS', pageBreakBefore: true));
  b.write(_table(
    ['S.No', 'Component', 'Technical Specification', 'Make / Brand', 'Qty'],
    [
      for (final item in q.bom)
        ['${item.slNo}', item.component, item.specification, item.make, item.qty],
    ],
    shares: [1, 3, 5, 3, 2],
    fontSize: 15,
  ));
  b.write(_heading('4. WARRANTIES & PERFORMANCE ASSURANCE', fill: _green));
  b.write(_bullet('Solar PV Modules: 12 years product warranty & 25 to 30 years linear power output warranty as per OEM norms.'));
  b.write(_bullet('Grid-Tie Solar Inverter: 5 to 10 years standard OEM warranty.'));
  b.write(_bullet('Mounting Structure & Workmanship: 5 years workmanship warranty against installation defects.'));
  b.write(_bullet('Remote Monitoring: Real-time generation monitoring configured via mobile app & cloud portal.'));

  // =========================================================================
  // PAGE 4: EXECUTION STEPS & SCOPE OF WORK
  // =========================================================================
  b.write(_heading('5. PROJECT EXECUTION STEPS', pageBreakBefore: true));
  b.write(_table(
    ['Step', 'Execution Stage', 'Key Deliverables'],
    const [
      ['01', 'Site Survey & Engineering', 'Shadow analysis, structural assessment & 3D layout'],
      ['02', 'DISCOM & Portal Filing', 'Feasibility approval & PM Surya Ghar registration'],
      ['03', 'Material Supply', 'Delivery of ALMM modules, inverter, GI structure & BOS'],
      ['04', 'Installation & Testing', 'Mechanical mounting, DC/AC cabling, earthing & LA'],
      ['05', 'Net-Metering & Handover', 'Bi-directional meter synchronization & subsidy claim'],
    ],
    shares: [1, 3, 6],
    fontSize: 17,
  ));
  b.write(_heading('6. SCOPE OF WORK'));
  b.write(_table(
    ['GENSOLAR EPC SCOPE', 'CUSTOMER SCOPE'],
    const [
      [
        'Complete engineering, shadow layout, supply of all BOM materials, mechanical & electrical installation, chemical earthing, lightning arrestor, DISCOM net-metering liaison, commissioning, and PM Surya Ghar portal documentation.',
        'Shadow-free roof access, water and construction power during work, KYC documents & latest electricity bill, roof civil readiness, safe material storage during installation, and timely stage-wise payments.',
      ],
    ],
    shares: [5, 5],
    fontSize: 17,
  ));

  // =========================================================================
  // PAGE 5: MONTH-WISE & YEAR-WISE GENERATION + PAYMENT TERMS (10/85/05)
  // =========================================================================
  b.write(_heading('7. MONTH-WISE ENERGY GENERATION VS USAGE (YEAR 1)', pageBreakBefore: true));
  b.write(_table(
    ['Month', 'Solar Generation (kWh)', 'Electricity Usage (kWh)', 'Net Balance (kWh)'],
    [
      for (final m in q.monthly)
        [
          m.label,
          '${m.solarKwh.round()}',
          '${m.usageKwh.round()}',
          '${(m.solarKwh - m.usageKwh).round() >= 0 ? '+' : ''}${(m.solarKwh - m.usageKwh).round()}',
        ],
    ],
    shares: [2, 3, 3, 3],
    fontSize: 15,
  ));
  b.write(_heading('8. YEAR-WISE GENERATION & CUMULATIVE SAVINGS (YEAR 1 TO YEAR 25)', fill: _green));
  b.write(_table(
    ['Year', 'Solar Output (kWh)', 'Usage (kWh)', 'Cumulative Savings'],
    [
      for (final y in q.yearly)
        ['Year ${y.year}', groupIndian(y.solarKwh), groupIndian(y.usageKwh), inr(y.cumulativeSavings)],
    ],
    shares: [2, 3, 2, 3],
    fontSize: 14,
  ));
  b.write(_heading('9. PAYMENT TERMS & SCHEDULE (10% / 85% / 05%)', fill: _orange));
  b.write(_table(
    ['Stage', 'Milestone Description', '%', 'Amount (INR)'],
    [
      for (final s in q.stages)
        [s.stage, s.description, '${s.pct}%', inr(s.amount)],
      ['Total Gross Payable', '100% Project Value (Subsidy credited directly to customer)', '100%', inr(q.grossCost)],
    ],
    shares: [3, 5, 1, 2],
    fontSize: 16,
  ));

  // =========================================================================
  // PAGE 6: TERMS & CONDITIONS (DEDUPLICATED)
  // =========================================================================
  b.write(_heading('10. TERMS & CONDITIONS', pageBreakBefore: true));
  b.write(_bullet('Quotation Validity: Valid for 15 days from ${p.dateLabel}. Subject to revision upon change in GST, government duties, or OEM module tariffs.'));
  b.write(_bullet('Subsidy Disbursal: PM Surya Ghar central subsidy (where eligible for Residential DCR on-grid plants) is credited directly to the beneficiary bank account post commissioning.'));
  b.write(_bullet('DISCOM & Net-Metering Fees: Standard liaison is included; any additional statutory DISCOM fees or load enhancement charges shall be paid at actuals.'));
  b.write(_bullet('Delivery & Installation: Material dispatch and complete installation within 15 to 25 working days from advance payment, feasibility approval, and clear site handover.'));
  b.write(_bullet('Civil & Extra Work: Standard GI structure and cabling up to 25m are included; extra cable length, special scaffolding, or roof civil modifications are billed at actuals.'));
  b.write(_bullet('Generation Estimate: Projected output is based on standard solar irradiance and may vary with weather, dust, shading, and grid availability.'));
  b.write(_bullet('Force Majeure & Jurisdiction: Subject to standard force majeure clauses and exclusive jurisdiction of courts in Hyderabad, Telangana.'));
  b.write(_heading('11. BANKING & PAYMENT MODE', fill: _green));
  b.write(_para(
    'All payments shall be made via NEFT / RTGS / IMPS / Cheque favouring Genesis Poweronics India Private Limited. Solar loan / EMI facilitation is available under JanSamarth / PM Surya Ghar.',
    size: 17,
    fill: _tintGreen,
    before: 60,
    after: 100,
  ));

  // =========================================================================
  // PAGE 7: SITE IMAGES + DEDICATED CONTACT + ACCEPTANCE
  // =========================================================================
  b.write(_heading('12. SITE IMAGES (BEFORE & AFTER INSTALLATION)', pageBreakBefore: true));
  b.write(_table(
    ['BEFORE INSTALLATION', 'AFTER INSTALLATION'],
    [
      [
        '\n\nExisting rooftop & shadow-free survey area\n(${p.sitePlace.isEmpty ? 'Project Site' : p.sitePlace})\n\n',
        '\n\nCompleted solar array, GI structure & neat AC/DC cabling\n(${p.sitePlace.isEmpty ? 'Project Site' : p.sitePlace})\n\n',
      ],
    ],
    shares: [1, 1],
    fontSize: 17,
  ));
  b.write(_heading('13. DEDICATED PROJECT CONTACT', fill: _green));
  b.write(_para(
    'Prepared By: $preparedByLine  |  Direct Mobile: $contactPhone\nCompany: Genesis Poweronics India Private Limited (Gensolar)',
    bold: true,
    size: 17,
    color: _navy,
    fill: _tintAmber,
    before: 60,
    after: 120,
  ));
  b.write(_heading('14. ACCEPTANCE AND AUTHORIZATION'));
  b.write(_para(
    'We accept this techno-commercial quotation (${p.quoteNumber}) for ${q.title} at ${p.sitePlace.isEmpty ? 'the project site' : p.sitePlace} for ${inr(q.grossCost)} and authorize Genesis Poweronics India Private Limited (Gensolar) to proceed with engineering, supply, installation, and DISCOM net-metering.',
    size: 17,
    before: 60,
    after: 220,
  ));
  b.write(_table(
    ['FOR GENSOLAR', 'CUSTOMER ACCEPTANCE'],
    [
      [
        '\n\n\n$preparedByLine\nMobile: $contactPhone',
        '\n\n\n${p.customerName.isEmpty ? 'Customer' : p.customerName}${p.customerMobile.isEmpty ? '' : ' (${p.customerMobile})'}\nSignature and date',
      ],
    ],
    shares: [1, 1],
    fontSize: 17,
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
      '${_run(headerLine, bold: true, size: 16, color: _navy)}<w:r><w:tab/></w:r>'
      '${_run('Ref: ${p.quoteNumber}  |  Page ', size: 14, color: _muted)}${field('PAGE')}${_run(' of ', size: 14, color: _muted)}${field('NUMPAGES')}</w:p></w:hdr>';

  final footerXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:ftr $_ns>${_imageXml(1, 2, 'Letterhead footer', pageW, fCy)}</w:ftr>';

  const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri" w:eastAsia="Calibri"/><w:sz w:val="18"/><w:szCs w:val="18"/><w:lang w:val="en-IN"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="75" w:line="252" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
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
