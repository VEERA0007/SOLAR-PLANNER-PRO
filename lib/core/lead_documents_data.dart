/// State-based 5-stage solar project document checklists
/// from initial Quotation through final Handover.

class LeadDocStageInfo {
  final String id;
  final String label;
  const LeadDocStageInfo(this.id, this.label);
}

class LeadDocStateOption {
  final String id;
  final String label;
  final String discomSummary;
  const LeadDocStateOption(this.id, this.label, this.discomSummary);
}

class LeadDocTemplate {
  final String key;
  final String stage;
  final String title;
  final bool required;
  const LeadDocTemplate({
    required this.key,
    required this.stage,
    required this.title,
    required this.required,
  });
}

const List<LeadDocStageInfo> kLeadDocumentStages = [
  LeadDocStageInfo('quotation', 'Quotation'),
  LeadDocStageInfo('kyc', 'KYC'),
  LeadDocStageInfo('discom_subsidy', 'DISCOM & Subsidy'),
  LeadDocStageInfo('installation', 'Installation'),
  LeadDocStageInfo('handover', 'Handover'),
];

const List<LeadDocStateOption> kSupportedDocumentStates = [
  LeadDocStateOption('telangana', 'Telangana', 'TGSPDCL / TGNPDCL'),
  LeadDocStateOption('andhra_pradesh', 'Andhra Pradesh', 'APEPDCL / APSPDCL / APCPDCL'),
  LeadDocStateOption('maharashtra', 'Maharashtra', 'MSEDCL'),
  LeadDocStateOption('karnataka', 'Karnataka', 'BESCOM / MESCOM / HESCOM / GESCOM / CESC'),
  LeadDocStateOption('tamil_nadu', 'Tamil Nadu', 'TANGEDCO'),
  LeadDocStateOption('gujarat', 'Gujarat', 'DGVCL / MGVCL / PGVCL / UGVCL'),
  LeadDocStateOption('other', 'Other India State', 'State DISCOM · PM Surya Ghar'),
];

String normalizeDocumentStateId(String? raw) {
  final s = (raw ?? '').trim().toLowerCase().replaceAll(RegExp(r'[^a-z]+'), '_');
  if (s.contains('telangana') || s == 'ts' || s == 'tg') return 'telangana';
  if (s.contains('andhra') || s == 'ap') return 'andhra_pradesh';
  if (s.contains('maharashtra') || s == 'mh') return 'maharashtra';
  if (s.contains('karnataka') || s == 'ka') return 'karnataka';
  if (s.contains('tamil') || s == 'tn') return 'tamil_nadu';
  if (s.contains('gujarat') || s == 'gj') return 'gujarat';
  return 'other';
}

String inferStateFromCity(String? cityOrAddress) {
  final c = (cityOrAddress ?? '').trim().toLowerCase();
  if (c.isEmpty) return 'other';
  if (RegExp(r'hyderabad|secunderabad|warangal|nizamabad|karimnagar|khammam|nalgonda|mahbubnagar|telangana|tgspdcl|tgnpdcl|rangareddy|medchal').hasMatch(c)) {
    return 'telangana';
  }
  if (RegExp(r'vijayawada|visakhapatnam|vizag|guntur|tirupati|nellore|kurnool|rajahmundry|kakinada|anantapur|kadapa|eluru|ongole|andhra|apepdcl|apspdcl|apcpdcl').hasMatch(c)) {
    return 'andhra_pradesh';
  }
  if (RegExp(r'mumbai|pune|nagpur|nashik|thane|aurangabad|solapur|kolhapur|maharashtra|msedcl').hasMatch(c)) {
    return 'maharashtra';
  }
  if (RegExp(r'bengaluru|bangalore|mysuru|mysore|hubli|dharwad|mangalore|belgaum|karnataka|bescom|mescom|hescom|gescom').hasMatch(c)) {
    return 'karnataka';
  }
  if (RegExp(r'chennai|coimbatore|madurai|trichy|salem|tirunelveli|erode|tamil nadu|tangedco').hasMatch(c)) {
    return 'tamil_nadu';
  }
  if (RegExp(r'ahmedabad|surat|vadodara|rajkot|bhavnagar|gandhinagar|gujarat|dgvcl|mgvcl|pgvcl|ugvcl').hasMatch(c)) {
    return 'gujarat';
  }
  return 'other';
}

LeadDocStateOption getDocumentStateInfo(String? stateId) {
  final norm = normalizeDocumentStateId(stateId);
  return kSupportedDocumentStates.firstWhere(
    (s) => s.id == norm,
    orElse: () => kSupportedDocumentStates.last,
  );
}

List<LeadDocTemplate> getChecklistTemplatesForState(String? stateId) {
  final st = normalizeDocumentStateId(stateId);
  final discomLabel = switch (st) {
    'telangana' => 'TGSPDCL / TGNPDCL',
    'andhra_pradesh' => 'APEPDCL / APSPDCL / APCPDCL',
    'maharashtra' => 'MSEDCL',
    'karnataka' => 'ESCOM',
    'tamil_nadu' => 'TANGEDCO',
    'gujarat' => 'Gujarat DISCOM',
    _ => 'State DISCOM',
  };

  return [
    // Stage 1: Quotation
    const LeadDocTemplate(key: 'quotation_pdf', stage: 'quotation', title: 'Signed Solar Quotation & Proposal', required: true),
    const LeadDocTemplate(key: 'roof_survey_photos', stage: 'quotation', title: 'Site Survey & Rooftop Photos', required: true),
    const LeadDocTemplate(key: 'electricity_bill', stage: 'quotation', title: 'Latest Electricity Bill / 12-Month Usage', required: true),
    // Stage 2: KYC
    const LeadDocTemplate(key: 'aadhaar_card', stage: 'kyc', title: 'Customer Aadhaar Card (Front & Back)', required: true),
    const LeadDocTemplate(key: 'pan_card', stage: 'kyc', title: 'Customer PAN Card', required: true),
    const LeadDocTemplate(key: 'bank_passbook', stage: 'kyc', title: 'Bank Passbook / Cancelled Cheque (Subsidy DBT)', required: true),
    const LeadDocTemplate(key: 'ownership_proof', stage: 'kyc', title: 'Property Ownership / Electricity Connection Proof', required: false),
    // Stage 3: DISCOM & Subsidy
    LeadDocTemplate(key: 'pm_surya_application', stage: 'discom_subsidy', title: 'PM Surya Ghar Portal Registration Screenshot', required: true),
    LeadDocTemplate(key: 'discom_feasibility', stage: 'discom_subsidy', title: '$discomLabel Technical Feasibility Approval', required: true),
    LeadDocTemplate(key: 'net_meter_agreement', stage: 'discom_subsidy', title: '$discomLabel Net Metering Agreement / Application', required: true),
    if (st == 'telangana')
      const LeadDocTemplate(key: 'tg_redco_ack', stage: 'discom_subsidy', title: 'TGSPDCL / TGNPDCL Meter Testing Fee Receipt', required: false),
    if (st == 'andhra_pradesh')
      const LeadDocTemplate(key: 'ap_net_meter_fee', stage: 'discom_subsidy', title: 'AP DISCOM Bi-Directional Meter Fee Receipt', required: false),
    // Stage 4: Installation
    const LeadDocTemplate(key: 'module_serials', stage: 'installation', title: 'Solar Panel Serial Numbers & DCR Certificate', required: true),
    const LeadDocTemplate(key: 'inverter_serial_photo', stage: 'installation', title: 'Inverter Nameplate & Wi-Fi Logger Serial Photo', required: true),
    const LeadDocTemplate(key: 'earthing_la_photos', stage: 'installation', title: 'Earthing, Lightning Arrester & ACDB/DCDB Photos', required: true),
    const LeadDocTemplate(key: 'sld_layout', stage: 'installation', title: 'Final As-Built Layout & Single Line Diagram (SLD)', required: false),
    // Stage 5: Handover
    const LeadDocTemplate(key: 'wcr_report', stage: 'handover', title: 'Work Completion Report (WCR) Signed', required: true),
    const LeadDocTemplate(key: 'net_meter_sync_photo', stage: 'handover', title: 'Net Meter Installation & Commissioning Photo', required: true),
    const LeadDocTemplate(key: 'warranty_pack', stage: 'handover', title: 'Panel & Inverter Warranty Certificates Pack', required: true),
    const LeadDocTemplate(key: 'handover_ack', stage: 'handover', title: 'Customer Handover & Final Payment Receipt', required: false),
  ];
}
