/**
 * State-wise solar project document checklists from Quotation to Handover / Closure.
 * Covers PM Surya Ghar universal documents plus DISCOM-specific state requirements.
 */

export type LeadDocumentStage =
  | 'quotation'
  | 'kyc'
  | 'discom_subsidy'
  | 'installation'
  | 'handover';

export type LeadDocumentStatus = 'pending' | 'uploaded' | 'verified' | 'rejected';

export interface LeadDocumentTemplate {
  key: string;
  label: string;
  stage: LeadDocumentStage;
  required: boolean;
  hint: string;
}

export interface LeadStateChecklistConfig {
  stateId: string;
  stateName: string;
  discomSummary: string;
  templates: LeadDocumentTemplate[];
}

export const LEAD_DOCUMENT_STAGES: Array<{
  id: LeadDocumentStage;
  label: string;
  shortLabel: string;
}> = [
  { id: 'quotation', label: '1. Quotation & Survey', shortLabel: 'Quotation' },
  { id: 'kyc', label: '2. KYC & Identity', shortLabel: 'KYC' },
  { id: 'discom_subsidy', label: '3. DISCOM & Subsidy', shortLabel: 'DISCOM' },
  { id: 'installation', label: '4. Installation & Technical', shortLabel: 'Install' },
  { id: 'handover', label: '5. Handover & Closure', shortLabel: 'Handover' },
];

const BASE_QUOTATION_DOCS: LeadDocumentTemplate[] = [
  {
    key: 'quotation_pdf',
    label: 'Signed Quotation / DPR',
    stage: 'quotation',
    required: true,
    hint: 'Approved commercial quotation or DPR PDF signed by customer',
  },
  {
    key: 'electricity_bill',
    label: 'Latest Electricity Bill & 12-Month USC History',
    stage: 'quotation',
    required: true,
    hint: 'Clear bill showing USC/SC number, sanctioned load, and category',
  },
  {
    key: 'site_survey_report',
    label: 'Site Survey & Roof Measurement Sheet',
    stage: 'quotation',
    required: true,
    hint: 'Roof area, azimuth, tilt, and shadow notes',
  },
  {
    key: 'roof_photos',
    label: 'Pre-Installation Roof & Meter Photos',
    stage: 'quotation',
    required: false,
    hint: 'Wide roof angles, inverter wall, and existing meter board',
  },
  {
    key: 'purchase_order',
    label: 'Customer Work Order / Booking Form',
    stage: 'quotation',
    required: true,
    hint: 'Signed order confirmation with advance payment ref',
  },
];

const BASE_KYC_DOCS: LeadDocumentTemplate[] = [
  {
    key: 'aadhaar_card',
    label: 'Aadhaar Card (Front & Back)',
    stage: 'kyc',
    required: true,
    hint: 'Matches electricity consumer name',
  },
  {
    key: 'pan_card',
    label: 'PAN Card',
    stage: 'kyc',
    required: true,
    hint: 'Mandatory for subsidy claim & GST invoicing',
  },
  {
    key: 'bank_proof',
    label: 'Cancelled Cheque / Bank Passbook Front Page',
    stage: 'kyc',
    required: true,
    hint: 'Active bank account in consumer name for DBT subsidy credit',
  },
  {
    key: 'passport_photo',
    label: 'Consumer Passport Size Photo',
    stage: 'kyc',
    required: false,
    hint: 'Required by select DISCOM portals',
  },
  {
    key: 'ownership_proof',
    label: 'Property Ownership Proof / Tax Receipt',
    stage: 'kyc',
    required: false,
    hint: 'House tax receipt, sale deed, or NOC if service is in family name',
  },
];

const BASE_INSTALLATION_DOCS: LeadDocumentTemplate[] = [
  {
    key: 'sld_wiring',
    label: 'SLD / Electrical Wiring Diagram',
    stage: 'installation',
    required: true,
    hint: 'Single Line Diagram with ACDB/DCDB, earthing & SPD ratings',
  },
  {
    key: 'serial_numbers_dcr',
    label: 'Panel & Inverter Serial Numbers + DCR Certificate',
    stage: 'installation',
    required: true,
    hint: 'Barcode list + ALMM / DCR undertaking for subsidy projects',
  },
  {
    key: 'installation_photos',
    label: 'Geo-Tagged Plant Installation Photos',
    stage: 'installation',
    required: true,
    hint: 'Modules, inverter, ACDB/DCDB, earthing pits, LA & customer selfie',
  },
  {
    key: 'earthing_report',
    label: 'Earthing, LA & Safety Checklist',
    stage: 'installation',
    required: false,
    hint: 'Resistance test value and structure anchoring sign-off',
  },
];

const BASE_HANDOVER_DOCS: LeadDocumentTemplate[] = [
  {
    key: 'work_completion_report',
    label: 'Joint Work Completion Report (WCR)',
    stage: 'handover',
    required: true,
    hint: 'Signed by vendor, customer & inspecting engineer',
  },
  {
    key: 'tax_invoice',
    label: 'Final GST Tax Invoice',
    stage: 'handover',
    required: true,
    hint: 'Final invoice matching serial numbers & net project cost',
  },
  {
    key: 'payment_receipts',
    label: 'All Payment Receipts',
    stage: 'handover',
    required: true,
    hint: 'Advance, dispatch, and final settlement receipts',
  },
  {
    key: 'warranty_handover',
    label: 'Warranty Cards & O&M Handover Kit',
    stage: 'handover',
    required: false,
    hint: 'Module performance warranty, inverter warranty & cleaning guide',
  },
  {
    key: 'subsidy_receipt',
    label: 'Subsidy Disbursement Confirmation',
    stage: 'handover',
    required: false,
    hint: 'PM Surya Ghar portal DBT credit screenshot / acknowledgement',
  },
];

const STATE_DISCOM_DOCS: Record<
  string,
  { stateName: string; discomSummary: string; docs: LeadDocumentTemplate[] }
> = {
  telangana: {
    stateName: 'Telangana',
    discomSummary: 'TGSPDCL / TGNPDCL & TGREDCO Net Metering',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar Portal Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'National portal application ID for Telangana consumer',
      },
      {
        key: 'ts_net_meter_app',
        label: 'TGSPDCL / TGNPDCL Net Metering Application',
        stage: 'discom_subsidy',
        required: true,
        hint: 'DISCOM online application acknowledgement',
      },
      {
        key: 'ts_feasibility',
        label: 'Technical Feasibility Approval (ADE / SE)',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Issued after transformer capacity & load verification',
      },
      {
        key: 'ts_agreement',
        label: 'Net Metering Agreement (₹200 Non-Judicial Stamp)',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Executed agreement between consumer & TGSPDCL/TGNPDCL',
      },
      {
        key: 'ts_commissioning',
        label: 'Bi-Directional Meter Sealing & Sync Certificate',
        stage: 'discom_subsidy',
        required: true,
        hint: 'ADE commissioning & net-meter installation certificate',
      },
    ],
  },
  andhra_pradesh: {
    stateName: 'Andhra Pradesh',
    discomSummary: 'APEPDCL / APSPDCL / APCPDCL Net Metering',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar Portal Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'National portal registration screenshot & reference number',
      },
      {
        key: 'ap_net_meter_app',
        label: 'AP DISCOM Net Metering Application',
        stage: 'discom_subsidy',
        required: true,
        hint: 'APEPDCL / APSPDCL / APCPDCL portal acknowledgement',
      },
      {
        key: 'ap_feasibility',
        label: 'AP DISCOM Feasibility & Load Check Approval',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Distribution transformer feasibility clearance',
      },
      {
        key: 'ap_agreement',
        label: 'Net Metering Bi-Partite Agreement',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Signed on applicable Andhra Pradesh stamp paper',
      },
      {
        key: 'ap_cei_sync',
        label: 'Net Meter Installation & Synchronization Report',
        stage: 'discom_subsidy',
        required: true,
        hint: 'AE/ADE sync report (+ CEIG approval if >10 kW)',
      },
    ],
  },
  maharashtra: {
    stateName: 'Maharashtra',
    discomSummary: 'MSEDCL (Mahavitaran) Rooftop Solar',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar Portal Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'National portal acknowledgement',
      },
      {
        key: 'mh_msedcl_app',
        label: 'MSEDCL Rooftop Solar Application & Sanction',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Mahavitaran consumer portal application PDF',
      },
      {
        key: 'mh_net_agreement',
        label: 'MSEDCL Net Metering Agreement (₹200 Stamp)',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Signed agreement with MSEDCL division office',
      },
      {
        key: 'mh_meter_release',
        label: 'Generation & Net Meter Test / Release Report',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Issued after meter testing & synchronization',
      },
    ],
  },
  karnataka: {
    stateName: 'Karnataka',
    discomSummary: 'BESCOM / HESCOM / GESCOM / MESCOM / CESC',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar Portal Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'National portal registration PDF',
      },
      {
        key: 'ka_srpt_app',
        label: 'ESCOM SRPT Application & Technical Feasibility',
        stage: 'discom_subsidy',
        required: true,
        hint: 'BESCOM/HESCOM/GESCOM/MESCOM/CESC approval',
      },
      {
        key: 'ka_ppa',
        label: 'Power Purchase / Net Metering Agreement (e-Stamp)',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Executed PPA / net-metering agreement',
      },
      {
        key: 'ka_commissioning',
        label: 'ESCOM Safety & Commissioning Certificate',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Bi-directional meter installation & CEIG (if applicable)',
      },
    ],
  },
  tamil_nadu: {
    stateName: 'Tamil Nadu',
    discomSummary: 'TANGEDCO / TNPDCL Rooftop Solar',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar Portal Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'National portal acknowledgement',
      },
      {
        key: 'tn_tangedco_app',
        label: 'TANGEDCO Net Feed-In / Net Metering Application',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Online application receipt & feasibility letter',
      },
      {
        key: 'tn_agreement',
        label: 'TANGEDCO Energy Agreement & Meter Test Report',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Signed agreement & bi-directional meter sealing slip',
      },
    ],
  },
  gujarat: {
    stateName: 'Gujarat',
    discomSummary: 'DGVCL / MGVCL / PGVCL / UGVCL (Surya Gujarat)',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar / Surya Gujarat Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Application registration & vendor selection slip',
      },
      {
        key: 'gj_feasibility',
        label: 'DISCOM Technical Feasibility & Estimate Paid Receipt',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Approved feasibility & meter charge receipt',
      },
      {
        key: 'gj_cei_meter',
        label: 'GEDA / CEI Clearance & Bidirectional Meter Report',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Joint inspection & meter sealing certificate',
      },
    ],
  },
  other: {
    stateName: 'Other Indian State',
    discomSummary: 'PM Surya Ghar / State DISCOM Net Metering',
    docs: [
      {
        key: 'pm_surya_reg',
        label: 'PM Surya Ghar Portal Registration',
        stage: 'discom_subsidy',
        required: true,
        hint: 'National portal registration acknowledgement',
      },
      {
        key: 'std_net_meter_app',
        label: 'State DISCOM Net Metering Application',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Local utility online application receipt',
      },
      {
        key: 'std_feasibility',
        label: 'Technical Feasibility Approval',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Approved load / transformer feasibility letter',
      },
      {
        key: 'std_agreement',
        label: 'Net Metering Agreement',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Signed agreement with utility',
      },
      {
        key: 'std_commissioning',
        label: 'Meter Sealing & Commissioning Certificate',
        stage: 'discom_subsidy',
        required: true,
        hint: 'Utility commissioning & sync slip',
      },
    ],
  },
};

export const SUPPORTED_DOCUMENT_STATES: Array<{ id: string; label: string }> = [
  { id: 'telangana', label: 'Telangana' },
  { id: 'andhra_pradesh', label: 'Andhra Pradesh' },
  { id: 'maharashtra', label: 'Maharashtra' },
  { id: 'karnataka', label: 'Karnataka' },
  { id: 'tamil_nadu', label: 'Tamil Nadu' },
  { id: 'gujarat', label: 'Gujarat' },
  { id: 'other', label: 'Other State (India)' },
];

export function getChecklistForState(rawState?: string | null): LeadStateChecklistConfig {
  const id = normalizeStateId(rawState);
  const cfg = STATE_DISCOM_DOCS[id] || STATE_DISCOM_DOCS.other;
  return {
    stateId: id in STATE_DISCOM_DOCS ? id : 'other',
    stateName: cfg.stateName,
    discomSummary: cfg.discomSummary,
    templates: [
      ...BASE_QUOTATION_DOCS,
      ...BASE_KYC_DOCS,
      ...cfg.docs,
      ...BASE_INSTALLATION_DOCS,
      ...BASE_HANDOVER_DOCS,
    ],
  };
}

export function normalizeStateId(raw?: string | null): string {
  const v = String(raw || '').trim().toLowerCase();
  if (!v) return 'telangana';
  if (v === 'telangana' || v === 'ts' || v === 'tg' || v.includes('telang')) return 'telangana';
  if (v === 'andhra_pradesh' || v === 'ap' || v.includes('andhra')) return 'andhra_pradesh';
  if (v === 'maharashtra' || v === 'mh' || v.includes('maharash')) return 'maharashtra';
  if (v === 'karnataka' || v === 'ka' || v.includes('karnat')) return 'karnataka';
  if (v === 'tamil_nadu' || v === 'tn' || v.includes('tamil')) return 'tamil_nadu';
  if (v === 'gujarat' || v === 'gj' || v.includes('gujar')) return 'gujarat';
  return 'other';
}

export function inferStateFromCity(city?: string | null): string {
  const c = String(city || '').trim().toLowerCase();
  if (!c) return 'telangana';
  if (/(hyderabad|secunderabad|warangal|karimnagar|khammam|nizamabad|nalgonda|mahbubnagar|medak|suryapet|siddipet|sangareddy|adilabad|mancherial)/.test(c)) {
    return 'telangana';
  }
  if (/(vijayawada|visakhapatnam|vizag|guntur|tirupati|nellore|kurnool|rajahmundry|kakinada|anantapur|kadapa|eluru|ongole|vizianagaram|srikakulam)/.test(c)) {
    return 'andhra_pradesh';
  }
  if (/(mumbai|pune|nagpur|nashik|thane|aurangabad|solapur|kolhapur|satara|amravati|jalgaon)/.test(c)) {
    return 'maharashtra';
  }
  if (/(bengaluru|bangalore|mysuru|mysore|hubballi|hubli|mangaluru|mangalore|belagavi|belgaum|davanagere|kalaburagi|ballari)/.test(c)) {
    return 'karnataka';
  }
  if (/(chennai|coimbatore|madurai|trichy|tiruchirappalli|salem|tirunelveli|erode|vellore|tuticorin)/.test(c)) {
    return 'tamil_nadu';
  }
  if (/(ahmedabad|surat|vadodara|rajkot|bhavnagar|jamnagar|gandhinagar|anand|vapi|mehsana)/.test(c)) {
    return 'gujarat';
  }
  return 'other';
}
