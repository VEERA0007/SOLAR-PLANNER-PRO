import crypto from 'crypto';
import fs from 'fs';
import path from 'path';
import type { Express, Request, Response } from 'express';
import {
  getActiveDataDir,
  getStorageDriveStatus,
  readJsonFromActiveDrive,
  writeJsonAtomicWithMirror,
} from './storageDriveConfig.ts';
import {
  resolveServerRoleActor,
  verifyAdminBearerHeader,
  type ResolvedServerRoleSession,
} from './localDirectoryStore.ts';
import {
  createMemoryRateLimiter,
  detectVerifiedImageType,
  resolveConfinedChildPath,
  scanImageBufferForThreats,
} from './securityGuard.ts';
import { resolveCentralSessionFromRequest } from './centralAuthDb.ts';

const MEDIA_INDEX_FILE = 'media-cache-index.json';
const ORG_SYNC_FILE = 'org-sync-store.json';
const MAX_IMAGE_BYTES = 6 * 1024 * 1024; // 6 MB cap per cached image

interface CachedMediaMeta {
  id: string;
  fileName: string;
  category: string;
  mimeType: string;
  bytes: number;
  sha256: string;
  ownerMobile: string;
  appName: string;
  savedAtIso: string;
}

interface MediaIndexStore {
  version: 1;
  updatedAtIso: string;
  items: CachedMediaMeta[];
}

interface OrgSyncStore {
  version: 1;
  updatedAtIso: string;
  actors: Record<
    string,
    {
      mobile: string;
      role: string;
      name: string;
      appName: string;
      deviceId: string;
      lastSyncedAtIso: string;
    }
  >;
  collections: Record<string, Record<string, Record<string, unknown>>>;
}

interface ResolvedAuthCaller {
  isAdmin: boolean;
  actor: ResolvedServerRoleSession | null;
}

function resolveAuthorizedCaller(req: Request): ResolvedAuthCaller | null {
  if (verifyAdminBearerHeader(req)) {
    return { isAdmin: true, actor: null };
  }
  const centralSession = resolveCentralSessionFromRequest(req);
  if (centralSession) {
    if (centralSession.role === 'admin') {
      return { isAdmin: true, actor: null };
    }
    return {
      isAdmin: false,
      actor: {
        role: centralSession.role,
        mobileNumber: centralSession.mobileNumber,
        displayName: centralSession.displayName,
        ticketHash: '',
      },
    };
  }
  const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
    string,
    unknown
  >;
  const role =
    req.headers['x-sync-role'] ||
    body.actorRole ||
    body.role ||
    req.query.role;
  const ticketHash =
    req.headers['x-sync-ticket'] ||
    body.ticketHash ||
    req.query.ticketHash;

  const actor = resolveServerRoleActor({ role, ticketHash });
  if (!actor) return null;
  return { isAdmin: false, actor };
}

function sanitizeSafeSegment(raw: unknown, fallback: string, maxLen = 48): string {
  const cleaned = String(raw || '')
    .trim()
    .replace(/[^a-zA-Z0-9_-]/g, '_')
    .slice(0, maxLen);
  return cleaned || fallback;
}

function loadMediaIndex(): MediaIndexStore {
  const loaded = readJsonFromActiveDrive<Partial<MediaIndexStore>>(MEDIA_INDEX_FILE);
  if (loaded && Array.isArray(loaded.items)) {
    return {
      version: 1,
      updatedAtIso:
        typeof loaded.updatedAtIso === 'string'
          ? loaded.updatedAtIso
          : new Date().toISOString(),
      items: loaded.items,
    };
  }
  return {
    version: 1,
    updatedAtIso: new Date().toISOString(),
    items: [],
  };
}

function loadOrgSyncStore(): OrgSyncStore {
  const loaded = readJsonFromActiveDrive<Partial<OrgSyncStore>>(ORG_SYNC_FILE);
  if (loaded && loaded.collections && typeof loaded.collections === 'object') {
    return {
      version: 1,
      updatedAtIso:
        typeof loaded.updatedAtIso === 'string'
          ? loaded.updatedAtIso
          : new Date().toISOString(),
      actors: loaded.actors && typeof loaded.actors === 'object' ? loaded.actors : {},
      collections: loaded.collections,
    };
  }
  return {
    version: 1,
    updatedAtIso: new Date().toISOString(),
    actors: {},
    collections: {},
  };
}

function parseAndScanImagePayload(
  raw: string
): { mimeType: string; ext: string; buffer: Buffer } | { error: string } {
  const trimmed = (raw || '').trim();
  if (!trimmed) return { error: 'Image payload is required.' };
  let b64 = trimmed;
  const match = /^data:(image\/[a-z0-9.+-]+);base64,(.+)$/is.exec(trimmed);
  if (match) {
    b64 = match[2];
  }
  let buffer: Buffer;
  try {
    buffer = Buffer.from(b64.replace(/\s+/g, ''), 'base64');
  } catch {
    return { error: 'Malformed base64 image payload.' };
  }

  // Binary magic-byte & anti-malware/polyglot content scan (never trust client MIME header)
  const scan = scanImageBufferForThreats(buffer, MAX_IMAGE_BYTES);
  if (!scan.safe) {
    return { error: scan.reason || 'Uploaded image failed security inspection.' };
  }

  const verified = detectVerifiedImageType(buffer);
  if (!verified) {
    return { error: 'Valid JPEG, PNG, or WebP image (up to 6 MB) is required.' };
  }

  return { mimeType: verified.mimeType, ext: verified.ext, buffer };
}

function writeMediaFileWithMirror(fileName: string, buffer: Buffer): void {
  const primaryDir = path.resolve(getActiveDataDir(), 'media-cache');
  fs.mkdirSync(primaryDir, { recursive: true });
  const primaryPath = resolveConfinedChildPath(primaryDir, fileName);
  if (!primaryPath) {
    throw new Error('Blocked unsafe media file path.');
  }
  const tmpPath = `${primaryPath}.${process.pid}.tmp`;
  fs.writeFileSync(tmpPath, buffer);
  fs.renameSync(tmpPath, primaryPath);

  try {
    const status = getStorageDriveStatus();
    if (status.mirrorPath) {
      const mirrorDir = path.resolve(status.mirrorPath, 'media-cache');
      fs.mkdirSync(mirrorDir, { recursive: true });
      const mirrorPath = resolveConfinedChildPath(mirrorDir, fileName);
      if (mirrorPath) {
        fs.writeFileSync(mirrorPath, buffer);
      }
    }
  } catch {
    // Non-fatal mirror write failure
  }
}

export function registerMediaAndOrgSyncRoutes(app: Express): void {
  const mediaRateLimit = createMemoryRateLimiter({
    maxRequests: 80,
    windowMs: 5 * 60 * 1000,
    message: 'Too many media sync requests. Please retry shortly.',
  });
  const orgSyncRateLimit = createMemoryRateLimiter({
    maxRequests: 90,
    windowMs: 5 * 60 * 1000,
    message: 'Too many organization sync requests. Please retry shortly.',
  });

  // 1. Upload / mirror an offline cached image (Authenticated + Anti-Malware Binary Scan)
  app.post('/api/media/cache', mediaRateLimit, (req: Request, res: Response) => {
    const caller = resolveAuthorizedCaller(req);
    if (!caller) {
      res.status(401).json({
        ok: false,
        error: 'Valid active sign-in credentials are required to upload cached media.',
      });
      return;
    }

    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const rawImage = String(body.dataUrl || body.base64 || '');
    const parsed = parseAndScanImagePayload(rawImage);
    if ('error' in parsed) {
      res.status(400).json({ ok: false, error: parsed.error });
      return;
    }

    const id = sanitizeSafeSegment(body.id, `img_${Date.now()}`);
    const category = sanitizeSafeSegment(body.category, 'general', 32);
    // Non-admin uploads are strictly bound to their verified account mobile number
    const ownerMobile = caller.isAdmin
      ? String(body.ownerMobile || '').replace(/\D/g, '').slice(-10)
      : caller.actor!.mobileNumber;
    const appName = sanitizeSafeSegment(body.appName, 'SOLAR_PLANNER', 40);
    const sha256 = crypto.createHash('sha256').update(parsed.buffer).digest('hex');
    const fileName = `${category}_${id}_${sha256.slice(0, 10)}.${parsed.ext}`;
    const savedAtIso = new Date().toISOString();

    try {
      writeMediaFileWithMirror(fileName, parsed.buffer);
      const index = loadMediaIndex();
      const meta: CachedMediaMeta = {
        id,
        fileName,
        category,
        mimeType: parsed.mimeType,
        bytes: parsed.buffer.length,
        sha256,
        ownerMobile,
        appName,
        savedAtIso,
      };
      index.items = [
        meta,
        ...index.items.filter((x) => x.id !== id && x.fileName !== fileName),
      ].slice(0, 5000);
      index.updatedAtIso = savedAtIso;
      writeJsonAtomicWithMirror(MEDIA_INDEX_FILE, index);

      res.json({
        ok: true,
        id,
        fileName,
        url: `/api/media/cache/${encodeURIComponent(fileName)}`,
        bytes: parsed.buffer.length,
        savedAtIso,
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: `Failed to store cached image: ${err instanceof Error ? err.message : String(err)}`,
      });
    }
  });

  // 2. List cached image metadata (Admin sees all; Employees/Customers only see their own files)
  app.get('/api/media/cache', mediaRateLimit, (req: Request, res: Response) => {
    const caller = resolveAuthorizedCaller(req);
    if (!caller) {
      res.status(401).json({
        ok: false,
        error: 'Authentication required to access cached media.',
      });
      return;
    }

    const requestedMobile = String(req.query.ownerMobile || '').replace(/\D/g, '').slice(-10);
    const mobileFilter = caller.isAdmin ? requestedMobile : caller.actor!.mobileNumber;
    const catFilter = String(req.query.category || '').trim().toLowerCase();
    const index = loadMediaIndex();
    const filtered = index.items.filter((item) => {
      if (mobileFilter && item.ownerMobile !== mobileFilter) return false;
      if (catFilter && item.category.toLowerCase() !== catFilter) return false;
      return true;
    });
    res.json({
      ok: true,
      total: filtered.length,
      items: filtered.slice(0, 200),
      updatedAtIso: index.updatedAtIso,
    });
  });

  // 3. Serve a cached image file safely (Authenticated + Ownership Verified + Path Confined)
  app.get('/api/media/cache/:fileName', mediaRateLimit, (req: Request, res: Response) => {
    const caller = resolveAuthorizedCaller(req);
    if (!caller) {
      res.status(401).json({
        ok: false,
        error: 'Authentication required to download cached media.',
      });
      return;
    }

    const fileName = String(req.params.fileName || '').trim();
    const mediaDir = path.resolve(getActiveDataDir(), 'media-cache');
    const targetPath = resolveConfinedChildPath(mediaDir, fileName);
    if (!targetPath) {
      res.status(400).json({ ok: false, error: 'Invalid file name.' });
      return;
    }

    if (!caller.isAdmin) {
      const index = loadMediaIndex();
      const meta = index.items.find((item) => item.fileName === fileName);
      if (!meta || meta.ownerMobile !== caller.actor!.mobileNumber) {
        res.status(403).json({ ok: false, error: 'Access denied to this media item.' });
        return;
      }
    }

    if (!fs.existsSync(targetPath)) {
      res.status(404).json({ ok: false, error: 'Cached image not found.' });
      return;
    }

    res.setHeader('Cache-Control', 'private, max-age=3600');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Disposition', `inline; filename="${path.basename(targetPath)}"`);
    res.sendFile(targetPath);
  });

  // 4. Organization-wide background sync push (Authenticated + Actor-Scoped)
  app.post('/api/org-sync/push', orgSyncRateLimit, (req: Request, res: Response) => {
    const caller = resolveAuthorizedCaller(req);
    if (!caller) {
      res.status(401).json({
        ok: false,
        error: 'Valid active sign-in credentials are required to sync organization records.',
      });
      return;
    }

    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const actorMobile = caller.isAdmin
      ? String(body.actorMobile || body.mobile || '').replace(/\D/g, '').slice(-10)
      : caller.actor!.mobileNumber;
    const actorRole = caller.isAdmin
      ? sanitizeSafeSegment(body.actorRole || body.role, 'admin', 24)
      : caller.actor!.role;
    const actorName = caller.isAdmin
      ? String(body.actorName || body.name || 'Admin').trim().slice(0, 120)
      : caller.actor!.displayName;
    const appName = String(body.appName || 'SOLAR PLANNER PRO').trim().slice(0, 60);
    const deviceId = sanitizeSafeSegment(body.deviceId, 'device_unknown', 64);
    const nowIso = new Date().toISOString();

    const incomingCols =
      body.collections && typeof body.collections === 'object'
        ? (body.collections as Record<string, unknown>)
        : {};

    try {
      const store = loadOrgSyncStore();
      if (actorMobile.length === 10) {
        store.actors[actorMobile] = {
          mobile: actorMobile,
          role: actorRole,
          name: actorName || store.actors[actorMobile]?.name || actorMobile,
          appName,
          deviceId,
          lastSyncedAtIso: nowIso,
        };
      }

      let mergedCount = 0;
      const allowedCollections =
        !caller.isAdmin && actorRole === 'customer'
          ? new Set(['maintenance', 'uscHistory', 'inverterPlants', 'profiles'])
          : new Set([
              'attendance',
              'leaves',
              'tourBills',
              'leads',
              'quotations',
              'maintenance',
              'uscHistory',
              'inverterPlants',
              'profiles',
            ]);

      for (const [colName, rawItems] of Object.entries(incomingCols)) {
        if (!allowedCollections.has(colName)) continue;
        if (!store.collections[colName]) store.collections[colName] = {};
        const items = Array.isArray(rawItems) ? rawItems : [];
        for (const raw of items.slice(0, 500)) {
          if (!raw || typeof raw !== 'object' || Array.isArray(raw)) continue;
          const rec = raw as Record<string, unknown>;
          if (JSON.stringify(rec).length > 32768) continue;
          const baseId = String(rec.id || rec.usc || rec.mobile || '').trim();
          if (!baseId) continue;
          const scopedId =
            actorMobile.length === 10
              ? `${actorMobile}_${sanitizeSafeSegment(baseId, 'rec', 80)}`
              : sanitizeSafeSegment(baseId, 'rec', 96);

          store.collections[colName][scopedId] = {
            ...rec,
            _syncId: scopedId,
            _actorMobile: actorMobile,
            _actorRole: actorRole,
            _actorName: actorName,
            _appName: appName,
            _syncedAtIso: nowIso,
          };
          mergedCount++;
        }
      }

      store.updatedAtIso = nowIso;
      writeJsonAtomicWithMirror(ORG_SYNC_FILE, store);

      res.json({
        ok: true,
        mergedCount,
        actorsCount: caller.isAdmin ? Object.keys(store.actors).length : 1,
        serverTimeIso: nowIso,
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: `Org sync failed: ${err instanceof Error ? err.message : String(err)}`,
      });
    }
  });

  // 5. Organization-wide synced snapshot (Admin gets full view; Employees/Customers strictly self-scoped)
  app.get('/api/org-sync/snapshot', orgSyncRateLimit, (req: Request, res: Response) => {
    const caller = resolveAuthorizedCaller(req);
    if (!caller) {
      res.status(401).json({
        ok: false,
        error: 'Authentication required to view organization sync records.',
      });
      return;
    }

    const requestedMobile = String(req.query.mobile || '').replace(/\D/g, '').slice(-10);
    const mobileFilter = caller.isAdmin ? requestedMobile : caller.actor!.mobileNumber;
    const store = loadOrgSyncStore();
    const media = loadMediaIndex();

    const collectionsOut: Record<string, Array<Record<string, unknown>>> = {};
    const counts: Record<string, number> = {};

    for (const [colName, map] of Object.entries(store.collections)) {
      const list = Object.values(map).filter((r) => {
        if (!mobileFilter) return true;
        return String(r._actorMobile || '') === mobileFilter;
      });
      collectionsOut[colName] = list;
      counts[colName] = list.length;
    }

    const visibleActors = caller.isAdmin
      ? Object.values(store.actors)
      : Object.values(store.actors).filter((a) => a.mobile === mobileFilter);
    const visibleMediaCount = caller.isAdmin
      ? media.items.length
      : media.items.filter((m) => m.ownerMobile === mobileFilter).length;

    res.json({
      ok: true,
      updatedAtIso: store.updatedAtIso,
      actors: visibleActors,
      counts: {
        ...counts,
        cachedImages: visibleMediaCount,
      },
      collections: collectionsOut,
    });
  });
}


export function bootstrapProStorageFolders(): {
  primaryDir: string;
  primaryMediaDir: string;
  mirrorDir: string | null;
  mirrorMediaDir: string | null;
} {
  const primaryDir = getActiveDataDir();
  const primaryMediaDir = path.join(primaryDir, 'media-cache');
  fs.mkdirSync(primaryMediaDir, { recursive: true });

  const orgFile = path.join(primaryDir, ORG_SYNC_FILE);
  if (!fs.existsSync(orgFile)) {
    writeJsonAtomicWithMirror(ORG_SYNC_FILE, loadOrgSyncStore());
  }
  const mediaFile = path.join(primaryDir, MEDIA_INDEX_FILE);
  if (!fs.existsSync(mediaFile)) {
    writeJsonAtomicWithMirror(MEDIA_INDEX_FILE, loadMediaIndex());
  }

  let mirrorDir: string | null = null;
  let mirrorMediaDir: string | null = null;
  try {
    const status = getStorageDriveStatus();
    if (status.mirrorPath) {
      mirrorDir = status.mirrorPath;
      mirrorMediaDir = path.join(status.mirrorPath, 'media-cache');
      fs.mkdirSync(mirrorMediaDir, { recursive: true });
    }
  } catch {
    // Non-fatal mirror folder creation error
  }
  return { primaryDir, primaryMediaDir, mirrorDir, mirrorMediaDir };
}
