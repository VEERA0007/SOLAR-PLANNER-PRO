import crypto from 'crypto';
import fs from 'fs';
import path from 'path';
import type { Express, Request, Response } from 'express';
import {
  getActiveDataDir,
  readJsonFromActiveDrive,
  resolveConfinedFilePath,
  writeJsonAtomicWithMirror,
} from './storageDriveConfig.ts';
import {
  resolveServerRoleActor,
  verifyAdminBearerHeader,
} from './localDirectoryStore.ts';
import {
  scanImageBufferForThreats,
  scanXlsxBufferForThreats,
} from './securityGuard.ts';
import {
  getChecklistForState,
  inferStateFromCity,
  normalizeStateId,
} from '../data/leadDocumentChecklists.ts';
import type {
  LeadDocumentStage,
  LeadDocumentStatus,
} from '../data/leadDocumentChecklists.ts';
import { isManagerOrAboveDesignation } from '../utils/roleHierarchy.ts';

const INDEX_FILE_NAME = 'lead-documents-index.json';
const DOCS_SUBDIR_NAME = 'lead-documents';
const MAX_DOC_BYTES = 8 * 1024 * 1024; // 8 MB per uploaded document

const DOWNLOAD_TOKEN_SECRET = crypto
  .createHash('sha256')
  .update(
    `${process.env.CENTRAL_AUTH_SECRET || process.env.ADMIN_SESSION_SECRET || crypto.randomBytes(32).toString('hex')}:lead-docs`
  )
  .digest();

const ALLOWED_EXTENSIONS = new Set([
  '.pdf',
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.doc',
  '.docx',
  '.xls',
  '.xlsx',
]);

const EXT_TO_MIME: Record<string, string> = {
  '.pdf': 'application/pdf',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.doc': 'application/msword',
  '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

const VALID_STAGES = new Set<LeadDocumentStage>([
  'quotation',
  'kyc',
  'discom_subsidy',
  'installation',
  'handover',
]);

const VALID_STATUSES = new Set<LeadDocumentStatus>([
  'pending',
  'uploaded',
  'verified',
  'rejected',
]);

export interface StoredLeadDocumentRecord {
  id: string;
  leadId: string;
  docKey: string;
  label: string;
  stage: LeadDocumentStage;
  required: boolean;
  status: LeadDocumentStatus;
  stateId: string;
  originalFileName?: string;
  storedRelPath?: string;
  mimeType?: string;
  sizeBytes?: number;
  notes?: string;
  uploadedByMobile?: string;
  uploadedByName?: string;
  uploadedAtIso?: string;
  verifiedByMobile?: string;
  verifiedByName?: string;
  verifiedAtIso?: string;
  updatedAtIso: string;
}

export interface StoredLeadFolder {
  leadId: string;
  customerName: string;
  mobileNumber: string;
  city: string;
  stateId: string;
  propertyType: string;
  estimatedKwp: number;
  monthlyBillInr: number;
  stage: string;
  source?: string;
  followUpDate?: string;
  notes?: string;
  ownerMobile: string;
  ownerName: string;
  documents: Record<string, StoredLeadDocumentRecord>;
  createdAtIso: string;
  updatedAtIso: string;
}

interface LeadDocumentsIndex {
  version: 1;
  leads: Record<string, StoredLeadFolder>;
  updatedAtIso: string;
}

function clampStr(v: unknown, max = 200): string {
  return String(v ?? '')
    .trim()
    .slice(0, max);
}

function safeId(raw: unknown, fallbackPrefix = 'id'): string {
  const clean = String(raw ?? '')
    .trim()
    .replace(/[^a-zA-Z0-9_-]/g, '_')
    .slice(0, 80);
  return clean || `${fallbackPrefix}_${Date.now()}`;
}

function safeFileName(raw: unknown): string {
  const base = path.basename(String(raw ?? 'document').replace(/\\/g, '/'));
  const cleaned = base.replace(/[^a-zA-Z0-9._ -]/g, '_').trim().slice(0, 120);
  return cleaned || 'document';
}

function getDocsBaseDir(): string {
  const base = path.resolve(getActiveDataDir(), DOCS_SUBDIR_NAME);
  if (!fs.existsSync(base)) {
    fs.mkdirSync(base, { recursive: true });
  }
  return base;
}

function resolveDocFilePath(relPath: string): string | null {
  const base = getDocsBaseDir();
  const resolved = path.resolve(base, relPath);
  if (!resolved.startsWith(base + path.sep)) return null;
  return resolved;
}

function loadIndex(): LeadDocumentsIndex {
  const existing = readJsonFromActiveDrive<LeadDocumentsIndex>(INDEX_FILE_NAME);
  if (existing && typeof existing === 'object' && existing.leads && typeof existing.leads === 'object') {
    return existing;
  }
  return {
    version: 1,
    leads: {},
    updatedAtIso: new Date().toISOString(),
  };
}

function saveIndex(index: LeadDocumentsIndex): void {
  index.updatedAtIso = new Date().toISOString();
  writeJsonAtomicWithMirror(INDEX_FILE_NAME, index);
}

function isSafeNonExecutableDocument(buf: Buffer, ext: string): { safe: boolean; reason?: string } {
  if (!buf || buf.length === 0) return { safe: false, reason: 'Uploaded file is empty.' };
  if (buf.length > MAX_DOC_BYTES) {
    return { safe: false, reason: `File exceeds maximum size limit (${Math.round(MAX_DOC_BYTES / (1024 * 1024))} MB).` };
  }

  // Block EICAR malware test signature
  const eicar = 'X5O!P%@AP[4\\PZX54(P^)7CC)7}$' + 'EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*';
  if (buf.includes(eicar, 0, 'latin1')) {
    return { safe: false, reason: 'Malware test signature detected and blocked.' };
  }

  if (ext === '.jpg' || ext === '.jpeg' || ext === '.png' || ext === '.webp') {
    return scanImageBufferForThreats(buf, MAX_DOC_BYTES);
  }
  if (ext === '.xlsx') {
    return scanXlsxBufferForThreats(buf, MAX_DOC_BYTES);
  }
  if (ext === '.pdf') {
    // Must begin with %PDF-
    if (buf.length < 5 || buf.subarray(0, 5).toString('latin1') !== '%PDF-') {
      return { safe: false, reason: 'Invalid PDF header. Upload a valid PDF file.' };
    }
    // Reject embedded JavaScript / launch actions inside PDFs
    const lower = buf.toString('latin1').toLowerCase();
    if (lower.includes('/launch') || lower.includes('/javascript') || lower.includes('/js ')) {
      return { safe: false, reason: 'Blocked PDF containing embedded scripts or launch actions.' };
    }
    return { safe: true };
  }
  if (ext === '.docx') {
    // ZIP OOXML header
    if (buf[0] !== 0x50 || buf[1] !== 0x4b || buf[2] !== 0x03 || buf[3] !== 0x04) {
      return { safe: false, reason: 'Invalid .docx archive signature.' };
    }
    const lower = buf.toString('latin1').toLowerCase();
    if (lower.includes('vbaproject.bin') || lower.includes('<!entity')) {
      return { safe: false, reason: 'Blocked unsafe .docx file containing macros or external entities.' };
    }
    return { safe: true };
  }
  if (ext === '.doc' || ext === '.xls') {
    // OLE2 Compound Document header
    const ole = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
    const ok = ole.every((b, idx) => buf[idx] === b);
    if (!ok) return { safe: false, reason: `Invalid ${ext} binary signature.` };
    return { safe: true };
  }
  return { safe: false, reason: 'Unsupported file type.' };
}

function signDownloadToken(leadId: string, docId: string, ownerScope: string): string {
  const exp = Math.floor(Date.now() / 1000) + 60 * 30; // 30 minutes
  const payload = `${leadId}.${docId}.${ownerScope}.${exp}`;
  const sig = crypto.createHmac('sha256', DOWNLOAD_TOKEN_SECRET).update(payload).digest('hex');
  return `${exp}.${ownerScope}.${sig}`;
}

function verifyDownloadToken(leadId: string, docId: string, token: string): boolean {
  const parts = String(token || '').split('.');
  if (parts.length !== 3) return false;
  const [expStr, ownerScope, sig] = parts;
  const exp = Number(expStr);
  if (!Number.isFinite(exp) || exp < Math.floor(Date.now() / 1000)) return false;
  if (!/^[a-f0-9]{64}$/.test(sig)) return false;
  const payload = `${leadId}.${docId}.${ownerScope}.${exp}`;
  const expected = crypto.createHmac('sha256', DOWNLOAD_TOKEN_SECRET).update(payload).digest('hex');
  const a = Buffer.from(sig, 'hex');
  const b = Buffer.from(expected, 'hex');
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

function authorizeLeadActor(req: Request): {
  isAdmin: boolean;
  isManagerOrAbove: boolean;
  mobileNumber: string;
  displayName: string;
  designation: string;
} | null {
  if (verifyAdminBearerHeader(req)) {
    return {
      isAdmin: true,
      isManagerOrAbove: true,
      mobileNumber: 'ADMIN',
      displayName: 'Administrator',
      designation: 'Admin',
    };
  }
  const actor = resolveServerRoleActor({
    role: req.body?.role,
    ticketHash: req.body?.ticketHash,
    mobileNumber: req.body?.mobileNumber,
  });
  if (!actor || actor.role !== 'employee') return null;
  const designation = actor.employeeRecord?.designation || 'Solar Executive';
  return {
    isAdmin: false,
    isManagerOrAbove: isManagerOrAboveDesignation(designation),
    mobileNumber: actor.mobileNumber,
    displayName: actor.employeeRecord?.fullName || actor.displayName,
    designation,
  };
}

function canAccessLead(
  auth: NonNullable<ReturnType<typeof authorizeLeadActor>>,
  lead: StoredLeadFolder
): boolean {
  if (auth.isAdmin || auth.isManagerOrAbove) return true;
  return lead.ownerMobile === auth.mobileNumber;
}

function computeProgress(lead: StoredLeadFolder) {
  const checklist = getChecklistForState(lead.stateId);
  const docs = Object.values(lead.documents || {});
  const byKey = new Map(docs.map((d) => [d.docKey, d]));

  let requiredTotal = 0;
  let requiredCompleted = 0;
  let uploadedCount = 0;
  let verifiedCount = 0;
  const missingRequiredLabels: string[] = [];

  for (const tpl of checklist.templates) {
    const rec = byKey.get(tpl.key);
    const done = rec && (rec.status === 'uploaded' || rec.status === 'verified');
    if (tpl.required) {
      requiredTotal += 1;
      if (done) requiredCompleted += 1;
      else missingRequiredLabels.push(tpl.label);
    }
  }

  for (const d of docs) {
    if (d.status === 'uploaded') uploadedCount += 1;
    if (d.status === 'verified') verifiedCount += 1;
  }

  const pct =
    requiredTotal > 0 ? Math.min(100, Math.round((requiredCompleted / requiredTotal) * 100)) : 0;

  return {
    totalTemplates: checklist.templates.length,
    requiredTotal,
    requiredCompleted,
    uploadedCount,
    verifiedCount,
    completionPct: pct,
    missingRequiredLabels,
  };
}

function serializeLead(lead: StoredLeadFolder, viewerScope: string) {
  const docsWithUrls = Object.values(lead.documents || {}).map((doc) => ({
    ...doc,
    downloadUrl: doc.storedRelPath
      ? `/api/lead-docs/file/${encodeURIComponent(lead.leadId)}/${encodeURIComponent(doc.id)}?token=${encodeURIComponent(
          signDownloadToken(lead.leadId, doc.id, viewerScope)
        )}`
      : undefined,
  }));
  return {
    leadId: lead.leadId,
    customerName: lead.customerName,
    mobileNumber: lead.mobileNumber,
    city: lead.city,
    stateId: lead.stateId,
    propertyType: lead.propertyType,
    estimatedKwp: lead.estimatedKwp,
    monthlyBillInr: lead.monthlyBillInr,
    stage: lead.stage === 'Proposal Sent' ? 'Documents' : lead.stage,
    source: lead.source,
    followUpDate: lead.followUpDate,
    notes: lead.notes,
    ownerMobile: lead.ownerMobile,
    ownerName: lead.ownerName,
    documents: docsWithUrls,
    progress: computeProgress(lead),
    createdAtIso: lead.createdAtIso,
    updatedAtIso: lead.updatedAtIso,
  };
}

export function registerLeadDocumentsRoutes(app: Express): void {
  // 1. List leads & document progress scoped to logged-in employee (Manager+ / Admin see all team leads)
  app.post('/api/lead-docs/list', (req: Request, res: Response) => {
    const auth = authorizeLeadActor(req);
    if (!auth) {
      res.status(401).json({ ok: false, error: 'Employee session required to access lead documents.' });
      return;
    }
    const index = loadIndex();
    const viewerScope = auth.isAdmin ? 'ADMIN' : auth.mobileNumber;
    const accessible = Object.values(index.leads)
      .filter((l) => canAccessLead(auth, l))
      .sort((a, b) => (b.updatedAtIso || '').localeCompare(a.updatedAtIso || ''))
      .map((l) => serializeLead(l, viewerScope));

    res.json({
      ok: true,
      isManagerOrAbove: auth.isManagerOrAbove,
      leads: accessible,
      updatedAtIso: index.updatedAtIso,
    });
  });

  // 2. Get / initialize a single lead folder & state-based documents list
  app.post('/api/lead-docs/get', (req: Request, res: Response) => {
    const auth = authorizeLeadActor(req);
    if (!auth) {
      res.status(401).json({ ok: false, error: 'Employee session required.' });
      return;
    }

    const leadId = safeId(req.body?.leadId, 'lead');
    const index = loadIndex();
    let lead = index.leads[leadId];

    if (lead && !canAccessLead(auth, lead)) {
      res.status(403).json({ ok: false, error: 'You do not have access to another employee’s lead documents.' });
      return;
    }

    if (!lead && req.body?.lead && typeof req.body.lead === 'object') {
      const incoming = req.body.lead as Record<string, unknown>;
      const city = clampStr(incoming.city, 80) || 'Hyderabad';
      const stateId = normalizeStateId(clampStr(incoming.state, 40) || inferStateFromCity(city));
      const nowIso = new Date().toISOString();
      lead = {
        leadId,
        customerName: clampStr(incoming.customerName, 120) || 'Customer',
        mobileNumber: clampStr(incoming.mobileNumber, 20).replace(/\D/g, '').slice(0, 15),
        city,
        stateId,
        propertyType: clampStr(incoming.propertyType, 40) || 'Residential',
        estimatedKwp: Math.max(0.5, Math.min(10000, Number(incoming.estimatedKwp) || 3)),
        monthlyBillInr: Math.max(0, Math.min(100000000, Number(incoming.monthlyBillInr) || 0)),
        stage: clampStr(incoming.stage, 40) === 'Proposal Sent' ? 'Documents' : clampStr(incoming.stage, 40) || 'New',
        source: clampStr(incoming.source, 40),
        followUpDate: clampStr(incoming.followUpDate, 20),
        notes: clampStr(incoming.notes, 800),
        ownerMobile:
          auth.isManagerOrAbove && clampStr(incoming.ownerMobile, 20).replace(/\D/g, '').length === 10
            ? clampStr(incoming.ownerMobile, 20).replace(/\D/g, '')
            : auth.mobileNumber,
        ownerName: clampStr(incoming.ownerName, 100) || auth.displayName,
        documents: {},
        createdAtIso: nowIso,
        updatedAtIso: nowIso,
      };
      index.leads[leadId] = lead;
      saveIndex(index);
    }

    if (!lead) {
      res.status(404).json({ ok: false, error: 'Lead folder not found.' });
      return;
    }

    const viewerScope = auth.isAdmin ? 'ADMIN' : auth.mobileNumber;
    res.json({
      ok: true,
      lead: serializeLead(lead, viewerScope),
      checklist: getChecklistForState(lead.stateId),
    });
  });

  // 3. Upsert lead metadata (sync stage/state/customer edits to server individual lead folder)
  app.post('/api/lead-docs/sync-lead', (req: Request, res: Response) => {
    const auth = authorizeLeadActor(req);
    if (!auth) {
      res.status(401).json({ ok: false, error: 'Employee session required.' });
      return;
    }

    const rawLead = req.body?.lead;
    if (!rawLead || typeof rawLead !== 'object') {
      res.status(400).json({ ok: false, error: 'Lead payload is required.' });
      return;
    }
    const incoming = rawLead as Record<string, unknown>;
    const leadId = safeId(incoming.id || incoming.leadId, 'lead');
    const index = loadIndex();
    const existing = index.leads[leadId];

    if (existing && !canAccessLead(auth, existing)) {
      res.status(403).json({ ok: false, error: 'Cannot modify another employee’s lead.' });
      return;
    }

    const city = clampStr(incoming.city, 80) || existing?.city || 'Hyderabad';
    const nextState = incoming.state
      ? normalizeStateId(clampStr(incoming.state, 40))
      : existing?.stateId || inferStateFromCity(city);
    const nowIso = new Date().toISOString();

    const updated: StoredLeadFolder = {
      leadId,
      customerName: clampStr(incoming.customerName, 120) || existing?.customerName || 'Customer',
      mobileNumber:
        clampStr(incoming.mobileNumber, 20).replace(/\D/g, '').slice(0, 15) ||
        existing?.mobileNumber ||
        '',
      city,
      stateId: nextState,
      propertyType: clampStr(incoming.propertyType, 40) || existing?.propertyType || 'Residential',
      estimatedKwp: Math.max(
        0.5,
        Math.min(10000, Number(incoming.estimatedKwp) || existing?.estimatedKwp || 3)
      ),
      monthlyBillInr: Math.max(
        0,
        Math.min(100000000, Number(incoming.monthlyBillInr) || existing?.monthlyBillInr || 0)
      ),
      stage:
        clampStr(incoming.stage, 40) === 'Proposal Sent'
          ? 'Documents'
          : clampStr(incoming.stage, 40) || existing?.stage || 'New',
      source: clampStr(incoming.source, 40) || existing?.source,
      followUpDate: clampStr(incoming.followUpDate, 20) || existing?.followUpDate,
      notes: incoming.notes !== undefined ? clampStr(incoming.notes, 800) : existing?.notes,
      ownerMobile: existing?.ownerMobile || auth.mobileNumber,
      ownerName: existing?.ownerName || auth.displayName,
      documents: existing?.documents || {},
      createdAtIso: existing?.createdAtIso || nowIso,
      updatedAtIso: nowIso,
    };

    index.leads[leadId] = updated;
    saveIndex(index);

    const viewerScope = auth.isAdmin ? 'ADMIN' : auth.mobileNumber;
    res.json({
      ok: true,
      lead: serializeLead(updated, viewerScope),
      checklist: getChecklistForState(updated.stateId),
    });
  });

  // 4. Upload a real document file into the individual lead's server folder
  app.post('/api/lead-docs/upload', (req: Request, res: Response) => {
    const auth = authorizeLeadActor(req);
    if (!auth) {
      res.status(401).json({ ok: false, error: 'Employee session required to upload documents.' });
      return;
    }

    const leadId = safeId(req.body?.leadId, 'lead');
    const docKey = safeId(req.body?.docKey, 'custom_doc');
    const label = clampStr(req.body?.label, 140) || docKey;
    const rawStage = clampStr(req.body?.stage, 30) as LeadDocumentStage;
    const stage: LeadDocumentStage = VALID_STAGES.has(rawStage) ? rawStage : 'quotation';
    const required = Boolean(req.body?.required);
    const notes = clampStr(req.body?.notes, 500);
    const originalFileName = safeFileName(req.body?.fileName);
    const ext = path.extname(originalFileName).toLowerCase();

    if (!ALLOWED_EXTENSIONS.has(ext)) {
      res.status(400).json({
        ok: false,
        error: `Unsupported file format (${ext || 'unknown'}). Allowed: PDF, JPG, PNG, WebP, DOC, DOCX, XLS, XLSX.`,
      });
      return;
    }

    const rawBase64 = String(req.body?.fileBase64 || '').trim();
    const base64Body = rawBase64.includes(',') ? rawBase64.split(',').pop() || '' : rawBase64;
    if (!base64Body) {
      res.status(400).json({ ok: false, error: 'No file content received.' });
      return;
    }

    let fileBuf: Buffer;
    try {
      fileBuf = Buffer.from(base64Body, 'base64');
    } catch {
      res.status(400).json({ ok: false, error: 'Invalid base64 file encoding.' });
      return;
    }

    const threatCheck = isSafeNonExecutableDocument(fileBuf, ext);
    if (!threatCheck.safe) {
      res.status(400).json({ ok: false, error: threatCheck.reason || 'File rejected by safety scan.' });
      return;
    }

    const index = loadIndex();
    let lead = index.leads[leadId];
    if (lead && !canAccessLead(auth, lead)) {
      res.status(403).json({ ok: false, error: 'You cannot upload documents to another employee’s lead.' });
      return;
    }

    const nowIso = new Date().toISOString();
    if (!lead) {
      const leadMeta = (req.body?.lead && typeof req.body.lead === 'object'
        ? req.body.lead
        : {}) as Record<string, unknown>;
      const city = clampStr(leadMeta.city, 80) || 'Hyderabad';
      lead = {
        leadId,
        customerName: clampStr(leadMeta.customerName, 120) || 'Customer',
        mobileNumber: clampStr(leadMeta.mobileNumber, 20).replace(/\D/g, '').slice(0, 15),
        city,
        stateId: normalizeStateId(clampStr(leadMeta.state || req.body?.stateId, 40) || inferStateFromCity(city)),
        propertyType: clampStr(leadMeta.propertyType, 40) || 'Residential',
        estimatedKwp: Math.max(0.5, Math.min(10000, Number(leadMeta.estimatedKwp) || 3)),
        monthlyBillInr: Math.max(0, Math.min(100000000, Number(leadMeta.monthlyBillInr) || 0)),
        stage: 'Documents',
        ownerMobile: auth.mobileNumber,
        ownerName: auth.displayName,
        documents: {},
        createdAtIso: nowIso,
        updatedAtIso: nowIso,
      };
      index.leads[leadId] = lead;
    }

    const docId = safeId(req.body?.docId || `${docKey}_${Date.now()}`, 'doc');
    const relFolder = path.join(safeId(lead.ownerMobile, 'emp'), leadId);
    const storedName = `${docId}${ext}`;
    const storedRelPath = path.join(relFolder, storedName).replace(/\\/g, '/');
    const absTarget = resolveDocFilePath(storedRelPath);
    if (!absTarget) {
      res.status(400).json({ ok: false, error: 'Invalid storage path.' });
      return;
    }

    fs.mkdirSync(path.dirname(absTarget), { recursive: true });
    // Also mirror safely via writeFileSync + atomic rename
    const tmpTarget = `${absTarget}.tmp-${process.pid}-${Date.now()}`;
    fs.writeFileSync(tmpTarget, fileBuf);
    fs.renameSync(tmpTarget, absTarget);

    // Replace previous file for the same docKey if one existed
    const prev = lead.documents[docKey];
    if (prev && prev.storedRelPath && prev.storedRelPath !== storedRelPath) {
      const prevAbs = resolveDocFilePath(prev.storedRelPath);
      if (prevAbs && fs.existsSync(prevAbs)) {
        try {
          fs.unlinkSync(prevAbs);
        } catch {
          // ignore cleanup failure
        }
      }
    }

    const rec: StoredLeadDocumentRecord = {
      id: docId,
      leadId,
      docKey,
      label,
      stage,
      required,
      status: 'uploaded',
      stateId: lead.stateId,
      originalFileName,
      storedRelPath,
      mimeType: EXT_TO_MIME[ext] || 'application/octet-stream',
      sizeBytes: fileBuf.length,
      notes: notes || prev?.notes,
      uploadedByMobile: auth.mobileNumber,
      uploadedByName: auth.displayName,
      uploadedAtIso: nowIso,
      updatedAtIso: nowIso,
    };

    lead.documents[docKey] = rec;
    lead.updatedAtIso = nowIso;
    saveIndex(index);

    const viewerScope = auth.isAdmin ? 'ADMIN' : auth.mobileNumber;
    res.json({
      ok: true,
      document: {
        ...rec,
        downloadUrl: `/api/lead-docs/file/${encodeURIComponent(leadId)}/${encodeURIComponent(docId)}?token=${encodeURIComponent(
          signDownloadToken(leadId, docId, viewerScope)
        )}`,
      },
      lead: serializeLead(lead, viewerScope),
    });
  });

  // 5. Update document status / review notes (verified / rejected / pending)
  app.post('/api/lead-docs/status', (req: Request, res: Response) => {
    const auth = authorizeLeadActor(req);
    if (!auth) {
      res.status(401).json({ ok: false, error: 'Employee session required.' });
      return;
    }

    const leadId = safeId(req.body?.leadId, 'lead');
    const docKey = safeId(req.body?.docKey, 'doc');
    const rawStatus = clampStr(req.body?.status, 24) as LeadDocumentStatus;
    if (!VALID_STATUSES.has(rawStatus)) {
      res.status(400).json({ ok: false, error: 'Invalid document status.' });
      return;
    }

    const index = loadIndex();
    const lead = index.leads[leadId];
    if (!lead) {
      res.status(404).json({ ok: false, error: 'Lead folder not found.' });
      return;
    }
    if (!canAccessLead(auth, lead)) {
      res.status(403).json({ ok: false, error: 'Access denied to another employee’s lead.' });
      return;
    }

    const existing = lead.documents[docKey];
    const nowIso = new Date().toISOString();
    lead.documents[docKey] = {
      id: existing?.id || safeId(`${docKey}_${Date.now()}`, 'doc'),
      leadId,
      docKey,
      label: existing?.label || clampStr(req.body?.label, 140) || docKey,
      stage: existing?.stage || (VALID_STAGES.has(req.body?.stage) ? req.body.stage : 'quotation'),
      required: existing?.required ?? Boolean(req.body?.required),
      status: rawStatus,
      stateId: lead.stateId,
      originalFileName: existing?.originalFileName,
      storedRelPath: existing?.storedRelPath,
      mimeType: existing?.mimeType,
      sizeBytes: existing?.sizeBytes,
      notes: req.body?.notes !== undefined ? clampStr(req.body.notes, 500) : existing?.notes,
      uploadedByMobile: existing?.uploadedByMobile,
      uploadedByName: existing?.uploadedByName,
      uploadedAtIso: existing?.uploadedAtIso,
      ...(rawStatus === 'verified'
        ? {
            verifiedByMobile: auth.mobileNumber,
            verifiedByName: auth.displayName,
            verifiedAtIso: nowIso,
          }
        : {}),
      updatedAtIso: nowIso,
    };
    lead.updatedAtIso = nowIso;
    saveIndex(index);

    const viewerScope = auth.isAdmin ? 'ADMIN' : auth.mobileNumber;
    res.json({ ok: true, lead: serializeLead(lead, viewerScope) });
  });

  // 6. Delete a document from a lead's server folder
  app.post('/api/lead-docs/delete', (req: Request, res: Response) => {
    const auth = authorizeLeadActor(req);
    if (!auth) {
      res.status(401).json({ ok: false, error: 'Employee session required.' });
      return;
    }

    const leadId = safeId(req.body?.leadId, 'lead');
    const docKey = safeId(req.body?.docKey, 'doc');
    const index = loadIndex();
    const lead = index.leads[leadId];
    if (!lead) {
      res.status(404).json({ ok: false, error: 'Lead folder not found.' });
      return;
    }
    if (!canAccessLead(auth, lead)) {
      res.status(403).json({ ok: false, error: 'Access denied.' });
      return;
    }

    const existing = lead.documents[docKey];
    if (existing?.storedRelPath) {
      const absPath = resolveDocFilePath(existing.storedRelPath);
      if (absPath && fs.existsSync(absPath)) {
        try {
          fs.unlinkSync(absPath);
        } catch {
          // ignore
        }
      }
    }
    delete lead.documents[docKey];
    lead.updatedAtIso = new Date().toISOString();
    saveIndex(index);

    const viewerScope = auth.isAdmin ? 'ADMIN' : auth.mobileNumber;
    res.json({ ok: true, lead: serializeLead(lead, viewerScope) });
  });

  // 7. Secure signed download/preview route (no directory traversal possible)
  app.get('/api/lead-docs/file/:leadId/:docId', (req: Request, res: Response) => {
    const leadId = safeId(req.params.leadId, '');
    const docId = safeId(req.params.docId, '');
    const token = String(req.query?.token || '');
    if (!leadId || !docId || !verifyDownloadToken(leadId, docId, token)) {
      res.status(403).json({ ok: false, error: 'Download link expired or invalid.' });
      return;
    }

    const index = loadIndex();
    const lead = index.leads[leadId];
    if (!lead) {
      res.status(404).json({ ok: false, error: 'Lead not found.' });
      return;
    }
    const doc = Object.values(lead.documents || {}).find((d) => d.id === docId);
    if (!doc || !doc.storedRelPath) {
      res.status(404).json({ ok: false, error: 'Document not found.' });
      return;
    }
    const absPath = resolveDocFilePath(doc.storedRelPath);
    if (!absPath || !fs.existsSync(absPath)) {
      res.status(404).json({ ok: false, error: 'Stored file missing on server.' });
      return;
    }

    res.setHeader('Content-Type', doc.mimeType || 'application/octet-stream');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Cache-Control', 'private, no-store');
    const safeDispName = safeFileName(doc.originalFileName || path.basename(absPath));
    res.setHeader('Content-Disposition', `inline; filename="${safeDispName}"`);
    res.sendFile(absPath);
  });

  // Ensure base dir & confine helper reference stay initialized cleanly
  void resolveConfinedFilePath;
}
