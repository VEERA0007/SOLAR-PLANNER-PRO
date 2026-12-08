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

const MEDIA_INDEX_FILE = 'media-cache-index.json';
const ORG_SYNC_FILE = 'org-sync-store.json';
const MAX_IMAGE_BYTES = 6 * 1024 * 1024; // 6 MB cap per cached image

const ALLOWED_MIME_EXT: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/jpg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};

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

function parseDataUrlOrBase64(
  raw: string,
  fallbackMime?: string
): { mimeType: string; ext: string; buffer: Buffer } | null {
  const trimmed = (raw || '').trim();
  if (!trimmed) return null;
  let mimeType = (fallbackMime || 'image/jpeg').toLowerCase().trim();
  let b64 = trimmed;
  const match = /^data:(image\/[a-z0-9.+-]+);base64,(.+)$/is.exec(trimmed);
  if (match) {
    mimeType = match[1].toLowerCase().trim();
    b64 = match[2];
  }
  const ext = ALLOWED_MIME_EXT[mimeType];
  if (!ext) return null;
  try {
    const buffer = Buffer.from(b64.replace(/\s+/g, ''), 'base64');
    if (buffer.length === 0 || buffer.length > MAX_IMAGE_BYTES) return null;
    return { mimeType, ext, buffer };
  } catch {
    return null;
  }
}

function writeMediaFileWithMirror(fileName: string, buffer: Buffer): void {
  const primaryDir = path.join(getActiveDataDir(), 'media-cache');
  fs.mkdirSync(primaryDir, { recursive: true });
  const primaryPath = path.join(primaryDir, fileName);
  const tmpPath = `${primaryPath}.${process.pid}.tmp`;
  fs.writeFileSync(tmpPath, buffer);
  fs.renameSync(tmpPath, primaryPath);

  try {
    const status = getStorageDriveStatus();
    if (status.mirrorPath) {
      const mirrorDir = path.join(status.mirrorPath, 'media-cache');
      fs.mkdirSync(mirrorDir, { recursive: true });
      fs.writeFileSync(path.join(mirrorDir, fileName), buffer);
    }
  } catch {
    // Non-fatal mirror write failure
  }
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

  // Seed initial org-sync & media-cache index files if absent so folders & backups reflect immediately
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

export function registerMediaAndOrgSyncRoutes(app: Express): void {
  // 1. Upload / mirror an offline cached image to the active server drive + backup mirror
  app.post('/api/media/cache', (req: Request, res: Response) => {
    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const rawImage = String(body.dataUrl || body.base64 || '');
    const parsed = parseDataUrlOrBase64(rawImage, String(body.mimeType || ''));
    if (!parsed) {
      res.status(400).json({
        ok: false,
        error: 'Valid JPEG, PNG, or WebP image (up to 6 MB) is required.',
      });
      return;
    }

    const id = sanitizeSafeSegment(body.id, `img_${Date.now()}`);
    const category = sanitizeSafeSegment(body.category, 'general', 32);
    const ownerMobile = String(body.ownerMobile || '').replace(/\D/g, '').slice(-10);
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
      index.items = [meta, ...index.items.filter((x) => x.id !== id && x.fileName !== fileName)].slice(
        0,
        5000
      );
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

  // 2. List cached image metadata stored on the server drive
  app.get('/api/media/cache', (req: Request, res: Response) => {
    const mobileFilter = String(req.query.ownerMobile || '').replace(/\D/g, '').slice(-10);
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

  // 3. Serve a cached image file safely
  app.get('/api/media/cache/:fileName', (req: Request, res: Response) => {
    const fileName = String(req.params.fileName || '').trim();
    if (!/^[a-zA-Z0-9._-]+$/.test(fileName) || fileName.includes('..')) {
      res.status(400).json({ ok: false, error: 'Invalid file name.' });
      return;
    }
    const targetPath = path.join(getActiveDataDir(), 'media-cache', fileName);
    if (!fs.existsSync(targetPath)) {
      res.status(404).json({ ok: false, error: 'Cached image not found.' });
      return;
    }
    res.setHeader('Cache-Control', 'public, max-age=31536000, immutable');
    res.sendFile(targetPath);
  });

  // 4. Organization-wide automatic background sync push (used by all field employees & branches)
  app.post('/api/org-sync/push', (req: Request, res: Response) => {
    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const actorMobile = String(body.actorMobile || body.mobile || '').replace(/\D/g, '').slice(-10);
    const actorRole = sanitizeSafeSegment(body.actorRole || body.role, 'employee', 24);
    const actorName = String(body.actorName || body.name || '').trim().slice(0, 120);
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
      const allowedCollections = new Set([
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
          if (!raw || typeof raw !== 'object') continue;
          const rec = raw as Record<string, unknown>;
          const baseId = String(rec.id || rec.usc || rec.mobile || '').trim();
          if (!baseId) continue;
          const scopedId =
            actorMobile.length === 10 && !baseId.includes(actorMobile)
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
        actorsCount: Object.keys(store.actors).length,
        serverTimeIso: nowIso,
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: `Org sync failed: ${err instanceof Error ? err.message : String(err)}`,
      });
    }
  });

  // 5. Organization-wide synced snapshot (for Admin / Manager / multi-branch visibility)
  app.get('/api/org-sync/snapshot', (req: Request, res: Response) => {
    const mobileFilter = String(req.query.mobile || '').replace(/\D/g, '').slice(-10);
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

    res.json({
      ok: true,
      updatedAtIso: store.updatedAtIso,
      actors: Object.values(store.actors),
      counts: {
        ...counts,
        cachedImages: media.items.length,
      },
      collections: collectionsOut,
    });
  });
}
