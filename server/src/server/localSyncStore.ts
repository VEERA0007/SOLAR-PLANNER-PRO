import type { Express, Request, Response } from 'express';
import {
  APP_RELEASE_VERSION,
  getStorageDriveStatus,
  readJsonFromActiveDrive,
  writeJsonAtomicWithMirror,
} from './storageDriveConfig.ts';
import {
  applyEmployeeNameUpdateFromSync,
  detectServerLanUrls,
  isValidServerSyncActor,
  verifyAdminBearerHeader,
} from './localDirectoryStore.ts';
import { resolveCentralSessionFromRequest } from './centralAuthDb.ts';

export type SyncCollectionKey =
  | 'uscHistory'
  | 'maintenanceRecords'
  | 'inverterPlants'
  | 'inverterLogs'
  | 'employeeAttendance'
  | 'employeeLeaves'
  | 'employeeTourBills'
  | 'employeeLeads'
  | 'employeeQuotations';

export interface SyncMutationInput {
  id: string;
  collection: SyncCollectionKey | 'employeeNameUpdate';
  action: 'upsert' | 'delete';
  recordId: string;
  payload?: Record<string, unknown>;
  updatedAtIso: string;
}

interface StoredSyncRecord {
  recordId: string;
  payload: Record<string, unknown>;
  updatedAtIso: string;
  deleted?: boolean;
  deviceId?: string;
}

interface LocalOperationsStoreData {
  version: 1;
  collections: Record<SyncCollectionKey, Record<string, StoredSyncRecord>>;
  updatedAtIso: string;
}

const OPERATIONS_FILE = 'local-solar-operations.json';

const VALID_COLLECTIONS: SyncCollectionKey[] = [
  'uscHistory',
  'maintenanceRecords',
  'inverterPlants',
  'inverterLogs',
  'employeeAttendance',
  'employeeLeaves',
  'employeeTourBills',
  'employeeLeads',
  'employeeQuotations',
];

const VALID_COLLECTION_SET = new Set<string>(VALID_COLLECTIONS);

const COLLECTION_LIMITS: Record<SyncCollectionKey, number> = {
  uscHistory: 200,
  maintenanceRecords: 500,
  inverterPlants: 150,
  inverterLogs: 1000,
  employeeAttendance: 500,
  employeeLeaves: 300,
  employeeTourBills: 300,
  employeeLeads: 500,
  employeeQuotations: 300,
};

const syncRateBuckets = new Map<string, { count: number; resetAtMs: number }>();

function checkSyncRateLimit(key: string, maxRequests: number, windowMs: number): boolean {
  const now = Date.now();
  const bucket = syncRateBuckets.get(key);
  if (!bucket || now > bucket.resetAtMs) {
    syncRateBuckets.set(key, { count: 1, resetAtMs: now + windowMs });
    return true;
  }
  if (bucket.count >= maxRequests) return false;
  bucket.count += 1;
  return true;
}

function getClientIp(req: Request): string {
  const forwarded = req.headers['x-forwarded-for'];
  if (typeof forwarded === 'string' && forwarded.trim()) {
    return forwarded.split(',')[0].trim();
  }
  return req.socket?.remoteAddress || 'unknown';
}

function createEmptyCollections(): Record<SyncCollectionKey, Record<string, StoredSyncRecord>> {
  return {
    uscHistory: {},
    maintenanceRecords: {},
    inverterPlants: {},
    inverterLogs: {},
    employeeAttendance: {},
    employeeLeaves: {},
    employeeTourBills: {},
    employeeLeads: {},
    employeeQuotations: {},
  };
}

export function loadLocalOperationsStore(): LocalOperationsStoreData {
  try {
    const parsed = readJsonFromActiveDrive<Partial<LocalOperationsStoreData>>(OPERATIONS_FILE);
    const collections = createEmptyCollections();
    if (parsed?.collections && typeof parsed.collections === 'object') {
      for (const col of VALID_COLLECTIONS) {
        const rawMap = parsed.collections[col];
        if (rawMap && typeof rawMap === 'object') {
          collections[col] = rawMap;
        }
      }
    }
    return {
      version: 1,
      collections,
      updatedAtIso:
        typeof parsed?.updatedAtIso === 'string' ? parsed.updatedAtIso : new Date().toISOString(),
    };
  } catch (err) {
    console.warn('[LocalSync] Failed to load operations store, initializing clean:', err);
    return {
      version: 1,
      collections: createEmptyCollections(),
      updatedAtIso: new Date().toISOString(),
    };
  }
}

function saveLocalOperationsStore(store: LocalOperationsStoreData): { mirrored: boolean } {
  store.updatedAtIso = new Date().toISOString();
  return writeJsonAtomicWithMirror(OPERATIONS_FILE, store);
}

function sanitizeRecordId(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  const cleaned = raw.trim().slice(0, 128);
  if (!cleaned || !/^[a-zA-Z0-9._:\-]+$/.test(cleaned)) return '';
  return cleaned;
}

function sanitizeIso(raw: unknown): string {
  if (typeof raw === 'string' && raw.length >= 10 && raw.length <= 40) {
    const ms = Date.parse(raw);
    if (Number.isFinite(ms)) return new Date(ms).toISOString();
  }
  return new Date().toISOString();
}

function pruneCollectionIfNeeded(
  map: Record<string, StoredSyncRecord>,
  maxItems: number
): void {
  const keys = Object.keys(map);
  if (keys.length <= maxItems) return;
  const sortedOldestFirst = keys.sort((a, b) =>
    (map[a]?.updatedAtIso || '').localeCompare(map[b]?.updatedAtIso || '')
  );
  const toDelete = sortedOldestFirst.slice(0, keys.length - maxItems);
  for (const k of toDelete) {
    delete map[k];
  }
}

export function getOperationsSnapshotCounts(): Record<SyncCollectionKey, number> {
  const store = loadLocalOperationsStore();
  const counts = {} as Record<SyncCollectionKey, number>;
  for (const col of VALID_COLLECTIONS) {
    counts[col] = Object.values(store.collections[col]).filter((item) => !item.deleted).length;
  }
  return counts;
}

export function registerLocalSyncRoutes(app: Express, port: number): void {
  // 1. Public Release & Server Reachability Check (Zero PII)
  app.get('/api/release/version', (_req: Request, res: Response) => {
    const drive = getStorageDriveStatus();
    res.json({
      ok: true,
      app: 'Solar Planner',
      version: APP_RELEASE_VERSION,
      releaseTag: `v${APP_RELEASE_VERSION}`,
      serverTimeIso: new Date().toISOString(),
      driveWritable: drive.primaryWritable,
      driveLabel: drive.primaryLabel,
      mirrorConfigured: Boolean(drive.mirrorPath),
      localUrls: detectServerLanUrls(port),
    });
  });

  // 2. Credential-Scoped / Admin-Authorized Offline Queue Push -> Active PC/Storage Drive
  app.post('/api/local-sync/push', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkSyncRateLimit(`push:${ip}`, 90, 5 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many sync push requests. Please wait shortly.' });
      return;
    }

    const centralSession = resolveCentralSessionFromRequest(req);
    const isAdmin =
      Boolean(verifyAdminBearerHeader(req)) || centralSession?.role === 'admin';
    const ticketHash = typeof req.body?.ticketHash === 'string' ? req.body.ticketHash : '';
    const role =
      req.body?.role === 'employee'
        ? 'employee'
        : req.body?.role === 'customer'
        ? 'customer'
        : centralSession?.role === 'employee' || centralSession?.role === 'customer'
        ? centralSession.role
        : null;

    if (
      !isAdmin &&
      !isValidServerSyncActor(role, ticketHash) &&
      !(centralSession && centralSession.role !== 'admin')
    ) {
      res.status(401).json({
        ok: false,
        error: 'Valid active session credentials are required to sync data to this storage server.',
      });
      return;
    }

    const deviceId =
      typeof req.body?.deviceId === 'string' ? req.body.deviceId.trim().slice(0, 80) : 'device';
    const rawOps = Array.isArray(req.body?.operations) ? req.body.operations.slice(0, 150) : [];
    if (rawOps.length === 0) {
      res.json({
        ok: true,
        appliedIds: [],
        skippedIds: [],
        serverTimeIso: new Date().toISOString(),
        releaseVersion: APP_RELEASE_VERSION,
      });
      return;
    }

    const store = loadLocalOperationsStore();
    const appliedIds: string[] = [];
    const skippedIds: string[] = [];
    let opsMutated = false;

    for (const raw of rawOps) {
      if (!raw || typeof raw !== 'object') continue;
      const op = raw as Partial<SyncMutationInput>;
      const opId = typeof op.id === 'string' ? op.id.trim().slice(0, 100) : '';
      if (!opId) continue;

      const updatedAtIso = sanitizeIso(op.updatedAtIso);

      // Special case: offline-queued employee display name edit -> route directly into localDirectoryStore
      if (op.collection === 'employeeNameUpdate') {
        const payload = (op.payload && typeof op.payload === 'object' ? op.payload : {}) as Record<
          string,
          unknown
        >;
        const ok = applyEmployeeNameUpdateFromSync({
          ticketHash: typeof payload.ticketHash === 'string' ? payload.ticketHash : ticketHash,
          mobileNumber: typeof payload.mobileNumber === 'string' ? payload.mobileNumber : '',
          fullName: typeof payload.fullName === 'string' ? payload.fullName : '',
          updatedAtIso,
        });
        if (ok) {
          appliedIds.push(opId);
        } else {
          skippedIds.push(opId);
        }
        continue;
      }

      if (typeof op.collection !== 'string' || !VALID_COLLECTION_SET.has(op.collection)) {
        skippedIds.push(opId);
        continue;
      }
      const collection = op.collection as SyncCollectionKey;
      const recordId = sanitizeRecordId(op.recordId);
      if (!recordId) {
        skippedIds.push(opId);
        continue;
      }

      // Guard payload size per record (max 32 KB serialized)
      const payload =
        op.payload && typeof op.payload === 'object' && !Array.isArray(op.payload)
          ? (op.payload as Record<string, unknown>)
          : {};
      if (JSON.stringify(payload).length > 32768) {
        skippedIds.push(opId);
        continue;
      }

      const colMap = store.collections[collection];
      const existing = colMap[recordId];

      // Last-write-wins timestamp conflict protection: ignore stale offline overwrites
      if (existing && existing.updatedAtIso > updatedAtIso) {
        appliedIds.push(opId);
        continue;
      }

      if (op.action === 'delete') {
        colMap[recordId] = {
          recordId,
          payload: {},
          updatedAtIso,
          deleted: true,
          deviceId,
        };
      } else {
        colMap[recordId] = {
          recordId,
          payload,
          updatedAtIso,
          deleted: false,
          deviceId,
        };
      }
      pruneCollectionIfNeeded(colMap, COLLECTION_LIMITS[collection]);
      appliedIds.push(opId);
      opsMutated = true;
    }

    let mirrored = false;
    if (opsMutated) {
      const saveRes = saveLocalOperationsStore(store);
      mirrored = saveRes.mirrored;
    }

    res.json({
      ok: true,
      appliedIds,
      skippedIds,
      mirrored,
      serverTimeIso: new Date().toISOString(),
      releaseVersion: APP_RELEASE_VERSION,
    });
  });

  // 3. Credential-Scoped / Admin-Authorized Incremental Pull from PC/Storage Drive
  app.post('/api/local-sync/pull', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkSyncRateLimit(`pull:${ip}`, 120, 5 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many sync pull requests.' });
      return;
    }

    const centralSession = resolveCentralSessionFromRequest(req);
    const isAdmin =
      Boolean(verifyAdminBearerHeader(req)) || centralSession?.role === 'admin';
    const ticketHash = typeof req.body?.ticketHash === 'string' ? req.body.ticketHash : '';
    const role =
      req.body?.role === 'employee'
        ? 'employee'
        : req.body?.role === 'customer'
        ? 'customer'
        : centralSession?.role === 'employee' || centralSession?.role === 'customer'
        ? centralSession.role
        : null;

    if (
      !isAdmin &&
      !isValidServerSyncActor(role, ticketHash) &&
      !(centralSession && centralSession.role !== 'admin')
    ) {
      res.status(401).json({
        ok: false,
        error: 'Valid active session credentials are required to pull data from this storage server.',
      });
      return;
    }

    const sinceIso = typeof req.body?.sinceIso === 'string' ? req.body.sinceIso.trim() : '';
    const requestedCols = Array.isArray(req.body?.collections)
      ? req.body.collections.filter(
          (c: unknown): c is SyncCollectionKey => typeof c === 'string' && VALID_COLLECTION_SET.has(c)
        )
      : VALID_COLLECTIONS;

    // Customer sessions only pull customer-safe collections
    const allowedCols: SyncCollectionKey[] =
      !isAdmin && role === 'customer'
        ? requestedCols.filter((c: SyncCollectionKey) => c === 'maintenanceRecords')
        : requestedCols;

    const store = loadLocalOperationsStore();
    const records: Partial<Record<SyncCollectionKey, StoredSyncRecord[]>> = {};

    for (const col of allowedCols) {
      const items = Object.values(store.collections[col]).filter((entry) => {
        if (!sinceIso) return !entry.deleted;
        return entry.updatedAtIso > sinceIso;
      });
      records[col] = items.sort((a, b) => b.updatedAtIso.localeCompare(a.updatedAtIso));
    }

    res.json({
      ok: true,
      records,
      serverTimeIso: new Date().toISOString(),
      releaseVersion: APP_RELEASE_VERSION,
    });
  });

  // 4. Admin-Only Summary of Operational Data Saved on the Storage Drive
  app.get('/api/local-sync/summary', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const store = loadLocalOperationsStore();
    res.json({
      ok: true,
      counts: getOperationsSnapshotCounts(),
      updatedAtIso: store.updatedAtIso,
      releaseVersion: APP_RELEASE_VERSION,
    });
  });
}
