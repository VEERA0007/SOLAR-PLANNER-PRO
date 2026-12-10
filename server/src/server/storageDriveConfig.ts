import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import path from 'path';

export interface ApprovedDriveOption {
  id: string;
  label: string;
  resolvedPath: string;
  kind: 'default' | 'env_primary' | 'env_mirror' | 'allowed_root' | 'detected_drive';
  exists: boolean;
  writable: boolean;
  freeGb: number | null;
  totalGb: number | null;
}

export interface DriveSnapshotSummary {
  fileName: string;
  createdAtIso: string;
  sizeBytes: number;
  mirrored: boolean;
}

export interface StorageDriveStatus {
  primaryDriveId: string;
  primaryPath: string;
  primaryLabel: string;
  primaryWritable: boolean;
  primaryFreeGb: number | null;
  primaryTotalGb: number | null;
  mirrorDriveId: string | null;
  mirrorPath: string | null;
  mirrorWritable: boolean;
  mirrorFreeGb: number | null;
  approvedDrives: ApprovedDriveOption[];
  snapshots: DriveSnapshotSummary[];
  releaseVersion: string;
  hostPlatform: string;
  hostName: string;
}

interface PersistedStorageSelection {
  version: 1;
  primaryDriveId: string | null;
  mirrorDriveId: string | null;
  updatedAtIso: string;
}

const DEFAULT_DATA_DIR = path.resolve(process.cwd(), 'data');
const CONFIG_DIR = path.resolve(process.cwd(), 'data');
const SELECTION_CONFIG_FILE = path.resolve(CONFIG_DIR, '.solar-storage-drive.json');
const MAX_SNAPSHOTS = 30;

function readPackageVersion(): string {
  const envVer = (process.env.APP_RELEASE_VERSION || '').trim().replace(/^v/i, '');
  if (envVer && /^[0-9]+\.[0-9]+\.[0-9]+([\-+][a-zA-Z0-9._-]+)?$/.test(envVer)) {
    return envVer;
  }
  try {
    const pkgPath = path.resolve(process.cwd(), 'package.json');
    if (fs.existsSync(pkgPath)) {
      const parsed = JSON.parse(fs.readFileSync(pkgPath, 'utf8')) as { version?: string };
      if (parsed.version && parsed.version !== '0.0.0') {
        return parsed.version;
      }
    }
  } catch {
    // Fallback below
  }
  return '1.0.0';
}

export const APP_RELEASE_VERSION = readPackageVersion();

function stableDriveId(prefix: string, resolvedPath: string): string {
  const digest = crypto.createHash('sha256').update(resolvedPath).digest('hex').slice(0, 10);
  return `${prefix}_${digest}`;
}

function isDangerousSystemPath(targetPath: string): boolean {
  const normalized = path.resolve(targetPath).replace(/\\/g, '/').toLowerCase();
  const forbiddenExact = new Set([
    '/',
    '/etc',
    '/bin',
    '/sbin',
    '/usr',
    '/boot',
    '/proc',
    '/sys',
    '/dev',
    '/root',
    'c:/windows',
    'c:/program files',
    'c:/program files (x86)',
  ]);
  if (forbiddenExact.has(normalized)) return true;
  if (
    normalized.startsWith('/etc/') ||
    normalized.startsWith('/proc/') ||
    normalized.startsWith('/sys/') ||
    normalized.startsWith('c:/windows/')
  ) {
    return true;
  }
  return false;
}

function sanitizeConfiguredPath(raw: string | undefined): string | null {
  if (!raw || typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed.includes('\0') || trimmed.length > 260) return null;
  try {
    const resolved = path.resolve(trimmed);
    if (isDangerousSystemPath(resolved)) return null;
    return resolved;
  } catch {
    return null;
  }
}

function probeDiskSpace(dirPath: string): { freeGb: number | null; totalGb: number | null } {
  try {
    const targetToStat = fs.existsSync(dirPath) ? dirPath : path.dirname(dirPath);
    if (!fs.existsSync(targetToStat)) {
      return { freeGb: null, totalGb: null };
    }
    const statfsFn = (fs as unknown as { statfsSync?: (p: string) => { bsize: number; bavail: number; blocks: number } }).statfsSync;
    if (typeof statfsFn !== 'function') {
      return { freeGb: null, totalGb: null };
    }
    const stats = statfsFn(targetToStat);
    const bsize = Number(stats.bsize) || 0;
    const freeBytes = bsize * (Number(stats.bavail) || 0);
    const totalBytes = bsize * (Number(stats.blocks) || 0);
    const gb = 1024 * 1024 * 1024;
    return {
      freeGb: Number((freeBytes / gb).toFixed(2)),
      totalGb: Number((totalBytes / gb).toFixed(2)),
    };
  } catch {
    return { freeGb: null, totalGb: null };
  }
}

function checkDirectoryWritable(dirPath: string): { exists: boolean; writable: boolean } {
  try {
    const exists = fs.existsSync(dirPath);
    if (exists) {
      fs.accessSync(dirPath, fs.constants.R_OK | fs.constants.W_OK);
      return { exists: true, writable: true };
    }
    // Check if parent directory exists and is writable so creating subfolder succeeds
    const parent = path.dirname(dirPath);
    if (fs.existsSync(parent)) {
      fs.accessSync(parent, fs.constants.W_OK);
      return { exists: false, writable: true };
    }
    return { exists: false, writable: false };
  } catch {
    return { exists: fs.existsSync(dirPath), writable: false };
  }
}

function detectWindowsExtraDrives(): { label: string; resolvedPath: string }[] {
  if (process.platform !== 'win32') return [];
  const detected: { label: string; resolvedPath: string }[] = [];
  // Scan D: through Z: on Windows laptops/desktops/storage servers for dedicated business data drives
  const letters = ['D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'];
  for (const letter of letters) {
    const root = `${letter}:\\`;
    try {
      if (fs.existsSync(root)) {
        detected.push({
          label: `Drive ${letter}:\\ (SolarPlantData)`,
          resolvedPath: path.join(root, 'SolarPlantData'),
        });
      }
    } catch {
      // Skip inaccessible drives
    }
  }
  return detected;
}

export function getApprovedDriveOptions(): ApprovedDriveOption[] {
  const seenPaths = new Set<string>();
  const options: ApprovedDriveOption[] = [];

  const addOption = (
    prefix: string,
    label: string,
    resolvedPath: string | null,
    kind: ApprovedDriveOption['kind']
  ) => {
    if (!resolvedPath) return;
    const key = process.platform === 'win32' ? resolvedPath.toLowerCase() : resolvedPath;
    if (seenPaths.has(key)) return;
    seenPaths.add(key);

    const { exists, writable } = checkDirectoryWritable(resolvedPath);
    const { freeGb, totalGb } = probeDiskSpace(resolvedPath);
    options.push({
      id: kind === 'default' ? 'default_app_data' : stableDriveId(prefix, resolvedPath),
      label,
      resolvedPath,
      kind,
      exists,
      writable,
      freeGb,
      totalGb,
    });
  };

  // 1. Env-configured Primary Drive (SOLAR_DATA_DIR)
  const envPrimary = sanitizeConfiguredPath(process.env.SOLAR_DATA_DIR);
  if (envPrimary) {
    addOption('env_primary', `Configured Primary Drive (${envPrimary})`, envPrimary, 'env_primary');
  }

  // 2. Default App Data Directory (./data)
  addOption('default', 'App Local Folder (./data)', DEFAULT_DATA_DIR, 'default');

  // 3. Env-configured Mirror Backup Drive (SOLAR_BACKUP_DIR)
  const envMirror = sanitizeConfiguredPath(process.env.SOLAR_BACKUP_DIR);
  if (envMirror) {
    addOption('env_mirror', `Configured Backup Drive (${envMirror})`, envMirror, 'env_mirror');
  }

  // 4. Extra Admin-approved drive roots from SOLAR_ALLOWED_DRIVE_ROOTS (comma-separated)
  const rawRoots = (process.env.SOLAR_ALLOWED_DRIVE_ROOTS || '').trim();
  if (rawRoots) {
    for (const part of rawRoots.split(',')) {
      const cleaned = sanitizeConfiguredPath(part);
      if (cleaned) {
        addOption('root', `Server Drive (${cleaned})`, cleaned, 'allowed_root');
      }
    }
  }

  // 5. Auto-detected secondary Windows drives (D:\, E:\, NAS mapped drives) when running on user's Windows PC
  for (const d of detectWindowsExtraDrives()) {
    addOption('win', d.label, d.resolvedPath, 'detected_drive');
  }

  return options;
}

function loadSelectionConfig(): PersistedStorageSelection {
  try {
    if (fs.existsSync(SELECTION_CONFIG_FILE)) {
      const parsed = JSON.parse(
        fs.readFileSync(SELECTION_CONFIG_FILE, 'utf8')
      ) as Partial<PersistedStorageSelection>;
      return {
        version: 1,
        primaryDriveId: typeof parsed.primaryDriveId === 'string' ? parsed.primaryDriveId : null,
        mirrorDriveId: typeof parsed.mirrorDriveId === 'string' ? parsed.mirrorDriveId : null,
        updatedAtIso:
          typeof parsed.updatedAtIso === 'string' ? parsed.updatedAtIso : new Date().toISOString(),
      };
    }
  } catch {
    // Ignore malformed selection file
  }
  return {
    version: 1,
    primaryDriveId: null,
    mirrorDriveId: null,
    updatedAtIso: new Date().toISOString(),
  };
}

function saveSelectionConfig(selection: PersistedStorageSelection): void {
  fs.mkdirSync(CONFIG_DIR, { recursive: true });
  const tmpPath = path.resolve(CONFIG_DIR, `.solar-storage-drive.${process.pid}.tmp`);
  if (!tmpPath.startsWith(CONFIG_DIR + path.sep)) {
    throw new Error('Invalid storage config path.');
  }
  fs.writeFileSync(tmpPath, JSON.stringify(selection, null, 2), 'utf8');
  fs.renameSync(tmpPath, SELECTION_CONFIG_FILE);
}

export function resolveActiveDrives(): {
  primary: ApprovedDriveOption;
  mirror: ApprovedDriveOption | null;
  allOptions: ApprovedDriveOption[];
} {
  const allOptions = getApprovedDriveOptions();
  const selection = loadSelectionConfig();

  const defaultPrimary =
    allOptions.find((o) => o.kind === 'env_primary') ||
    allOptions.find((o) => o.id === 'default_app_data') ||
    allOptions[0];

  const primary =
    (selection.primaryDriveId && allOptions.find((o) => o.id === selection.primaryDriveId)) ||
    defaultPrimary;

  let mirror: ApprovedDriveOption | null = null;
  if (selection.mirrorDriveId === 'none') {
    mirror = null;
  } else if (selection.mirrorDriveId) {
    const found = allOptions.find((o) => o.id === selection.mirrorDriveId);
    if (found && found.id !== primary.id) mirror = found;
  } else {
    const envMirror = allOptions.find((o) => o.kind === 'env_mirror');
    if (envMirror && envMirror.id !== primary.id) mirror = envMirror;
  }

  return { primary, mirror, allOptions };
}

export function getActiveDataDir(): string {
  return resolveActiveDrives().primary.resolvedPath;
}

export function getMirrorBackupDir(): string | null {
  return resolveActiveDrives().mirror?.resolvedPath || null;
}

export function resolveConfinedFilePath(baseDir: string, safeFileName: string): string {
  if (!/^[a-zA-Z0-9._-]+$/.test(safeFileName) || safeFileName.includes('..')) {
    throw new Error('Invalid storage filename.');
  }
  const resolvedBase = path.resolve(baseDir);
  const fullPath = path.resolve(resolvedBase, safeFileName);
  if (!fullPath.startsWith(resolvedBase + path.sep)) {
    throw new Error('Storage path confinement violation.');
  }
  return fullPath;
}

export function readJsonFromActiveDrive<T>(safeFileName: string): T | null {
  const primaryDir = getActiveDataDir();
  const primaryFile = resolveConfinedFilePath(primaryDir, safeFileName);
  if (fs.existsSync(primaryFile)) {
    return JSON.parse(fs.readFileSync(primaryFile, 'utf8')) as T;
  }
  // Fallback to default ./data if the user just switched drives and hasn't migrated yet
  if (primaryDir !== DEFAULT_DATA_DIR) {
    const fallbackFile = resolveConfinedFilePath(DEFAULT_DATA_DIR, safeFileName);
    if (fs.existsSync(fallbackFile)) {
      return JSON.parse(fs.readFileSync(fallbackFile, 'utf8')) as T;
    }
  }
  return null;
}

export function writeJsonAtomicWithMirror(
  safeFileName: string,
  payload: unknown
): { mirrored: boolean } {
  const serialized = JSON.stringify(payload, null, 2);
  const { primary, mirror } = resolveActiveDrives();

  // 1. Atomic write to Primary Data Drive
  fs.mkdirSync(primary.resolvedPath, { recursive: true });
  const targetFile = resolveConfinedFilePath(primary.resolvedPath, safeFileName);
  const tempFile = resolveConfinedFilePath(
    primary.resolvedPath,
    `${safeFileName}.${process.pid}.${Date.now()}.tmp`
  );
  fs.writeFileSync(tempFile, serialized, 'utf8');
  fs.renameSync(tempFile, targetFile);

  // 2. Best-effort atomic mirror to Secondary Backup Drive (if configured)
  let mirrored = false;
  if (mirror && mirror.resolvedPath !== primary.resolvedPath) {
    try {
      fs.mkdirSync(mirror.resolvedPath, { recursive: true });
      const mirrorTarget = resolveConfinedFilePath(mirror.resolvedPath, safeFileName);
      const mirrorTemp = resolveConfinedFilePath(
        mirror.resolvedPath,
        `${safeFileName}.${process.pid}.${Date.now()}.tmp`
      );
      fs.writeFileSync(mirrorTemp, serialized, 'utf8');
      fs.renameSync(mirrorTemp, mirrorTarget);
      mirrored = true;
    } catch (err) {
      console.warn('[StorageDrive] Mirror drive write skipped:', err);
    }
  }

  return { mirrored };
}

export function readBufferFromActiveDrive(safeFileName: string): {
  buffer: Buffer;
  filePath: string;
  mtimeIso: string;
  sizeBytes: number;
} | null {
  const primaryDir = getActiveDataDir();
  const primaryFile = resolveConfinedFilePath(primaryDir, safeFileName);
  if (fs.existsSync(primaryFile)) {
    const stat = fs.statSync(primaryFile);
    return {
      buffer: fs.readFileSync(primaryFile),
      filePath: primaryFile,
      mtimeIso: stat.mtime.toISOString(),
      sizeBytes: stat.size,
    };
  }
  if (primaryDir !== DEFAULT_DATA_DIR) {
    const fallbackFile = resolveConfinedFilePath(DEFAULT_DATA_DIR, safeFileName);
    if (fs.existsSync(fallbackFile)) {
      const stat = fs.statSync(fallbackFile);
      return {
        buffer: fs.readFileSync(fallbackFile),
        filePath: fallbackFile,
        mtimeIso: stat.mtime.toISOString(),
        sizeBytes: stat.size,
      };
    }
  }
  return null;
}

export function writeBufferAtomicWithMirror(
  safeFileName: string,
  content: Buffer
): { filePath: string; sizeBytes: number; mirrored: boolean } {
  const { primary, mirror } = resolveActiveDrives();

  fs.mkdirSync(primary.resolvedPath, { recursive: true });
  const targetFile = resolveConfinedFilePath(primary.resolvedPath, safeFileName);
  const tempFile = resolveConfinedFilePath(
    primary.resolvedPath,
    `${safeFileName}.${process.pid}.${Date.now()}.tmp`
  );
  fs.writeFileSync(tempFile, content);
  fs.renameSync(tempFile, targetFile);

  let mirrored = false;
  if (mirror && mirror.resolvedPath !== primary.resolvedPath) {
    try {
      fs.mkdirSync(mirror.resolvedPath, { recursive: true });
      const mirrorTarget = resolveConfinedFilePath(mirror.resolvedPath, safeFileName);
      const mirrorTemp = resolveConfinedFilePath(
        mirror.resolvedPath,
        `${safeFileName}.${process.pid}.${Date.now()}.tmp`
      );
      fs.writeFileSync(mirrorTemp, content);
      fs.renameSync(mirrorTemp, mirrorTarget);
      mirrored = true;
    } catch (err) {
      console.warn('[StorageDrive] Mirror binary write skipped:', err);
    }
  }

  return { filePath: targetFile, sizeBytes: content.length, mirrored };
}

export function listDriveSnapshots(): DriveSnapshotSummary[] {
  const { primary, mirror } = resolveActiveDrives();
  const snapDir = path.resolve(primary.resolvedPath, 'snapshots');
  if (!snapDir.startsWith(primary.resolvedPath + path.sep) || !fs.existsSync(snapDir)) {
    return [];
  }
  const mirrorSnapDir = mirror ? path.resolve(mirror.resolvedPath, 'snapshots') : null;
  try {
    const files = fs
      .readdirSync(snapDir)
      .filter((f) => /^solar-snapshot-[a-zA-Z0-9._-]+\.json$/.test(f))
      .sort((a, b) => b.localeCompare(a))
      .slice(0, 20);

    return files.map((fileName) => {
      const full = path.resolve(snapDir, fileName);
      const stat = fs.statSync(full);
      const mirrored = Boolean(
        mirrorSnapDir && fs.existsSync(path.resolve(mirrorSnapDir, fileName))
      );
      return {
        fileName,
        createdAtIso: stat.mtime.toISOString(),
        sizeBytes: stat.size,
        mirrored,
      };
    });
  } catch {
    return [];
  }
}

export function createDriveSnapshot(bundleData: Record<string, unknown>): DriveSnapshotSummary {
  const { primary, mirror } = resolveActiveDrives();
  const snapDir = path.resolve(primary.resolvedPath, 'snapshots');
  if (!snapDir.startsWith(primary.resolvedPath + path.sep)) {
    throw new Error('Invalid snapshot directory.');
  }
  fs.mkdirSync(snapDir, { recursive: true });

  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  const fileName = `solar-snapshot-${stamp}.json`;
  const target = path.resolve(snapDir, fileName);
  const serialized = JSON.stringify(
    {
      app: 'Solar Planner',
      releaseVersion: APP_RELEASE_VERSION,
      snapshotAtIso: new Date().toISOString(),
      primaryDrivePath: primary.resolvedPath,
      ...bundleData,
    },
    null,
    2
  );
  fs.writeFileSync(target, serialized, 'utf8');

  // Prune snapshots beyond MAX_SNAPSHOTS
  try {
    const existing = fs
      .readdirSync(snapDir)
      .filter((f) => /^solar-snapshot-[a-zA-Z0-9._-]+\.json$/.test(f))
      .sort((a, b) => b.localeCompare(a));
    for (const stale of existing.slice(MAX_SNAPSHOTS)) {
      fs.unlinkSync(path.resolve(snapDir, stale));
    }
  } catch {
    // Best-effort prune
  }

  let mirrored = false;
  if (mirror && mirror.resolvedPath !== primary.resolvedPath) {
    try {
      const mirrorSnapDir = path.resolve(mirror.resolvedPath, 'snapshots');
      fs.mkdirSync(mirrorSnapDir, { recursive: true });
      fs.writeFileSync(path.resolve(mirrorSnapDir, fileName), serialized, 'utf8');
      mirrored = true;
    } catch (err) {
      console.warn('[StorageDrive] Failed to mirror snapshot:', err);
    }
  }

  const stat = fs.statSync(target);
  return {
    fileName,
    createdAtIso: stat.mtime.toISOString(),
    sizeBytes: stat.size,
    mirrored,
  };
}

export function selectApprovedStorageDrives(params: {
  primaryDriveId?: string;
  mirrorDriveId?: string | null;
  migrateExistingFiles?: boolean;
}): StorageDriveStatus {
  const before = resolveActiveDrives();
  const options = before.allOptions;
  const currentSel = loadSelectionConfig();

  let nextPrimaryId = currentSel.primaryDriveId || before.primary.id;
  if (params.primaryDriveId) {
    const found = options.find((o) => o.id === params.primaryDriveId);
    if (!found) {
      throw new Error('Selected primary drive is not in the server-approved drive list.');
    }
    if (!found.writable) {
      throw new Error(`Selected drive path (${found.resolvedPath}) is not writable by this server.`);
    }
    nextPrimaryId = found.id;
  }

  let nextMirrorId = currentSel.mirrorDriveId;
  if (params.mirrorDriveId !== undefined) {
    if (params.mirrorDriveId === null || params.mirrorDriveId === '' || params.mirrorDriveId === 'none') {
      nextMirrorId = 'none';
    } else {
      const foundMirror = options.find((o) => o.id === params.mirrorDriveId);
      if (!foundMirror) {
        throw new Error('Selected backup drive is not in the server-approved drive list.');
      }
      if (!foundMirror.writable) {
        throw new Error(
          `Selected backup drive path (${foundMirror.resolvedPath}) is not writable by this server.`
        );
      }
      if (foundMirror.id === nextPrimaryId) {
        throw new Error('Mirror backup drive must be different from the Primary Data Drive.');
      }
      nextMirrorId = foundMirror.id;
    }
  }

  const nextPrimaryOpt = options.find((o) => o.id === nextPrimaryId) || before.primary;
  fs.mkdirSync(nextPrimaryOpt.resolvedPath, { recursive: true });

  // Safely copy core JSON files when moving to a newly chosen drive so zero data is lost
  if (
    params.migrateExistingFiles !== false &&
    nextPrimaryOpt.resolvedPath !== before.primary.resolvedPath
  ) {
    const coreFiles = [
      'local-solar-directory.json',
      'local-solar-operations.json',
      'local-inverter-vault.json',
      'inverters.xlsx',
      'customers.xlsx',
      'employees.xlsx',
    ];
    for (const fileName of coreFiles) {
      const src = resolveConfinedFilePath(before.primary.resolvedPath, fileName);
      const dst = resolveConfinedFilePath(nextPrimaryOpt.resolvedPath, fileName);
      if (fs.existsSync(src) && !fs.existsSync(dst)) {
        fs.copyFileSync(src, dst);
      }
    }
  }

  saveSelectionConfig({
    version: 1,
    primaryDriveId: nextPrimaryId,
    mirrorDriveId: nextMirrorId,
    updatedAtIso: new Date().toISOString(),
  });

  return getStorageDriveStatus();
}

export function getStorageDriveStatus(): StorageDriveStatus {
  const { primary, mirror, allOptions } = resolveActiveDrives();
  return {
    primaryDriveId: primary.id,
    primaryPath: primary.resolvedPath,
    primaryLabel: primary.label,
    primaryWritable: primary.writable,
    primaryFreeGb: primary.freeGb,
    primaryTotalGb: primary.totalGb,
    mirrorDriveId: mirror ? mirror.id : null,
    mirrorPath: mirror ? mirror.resolvedPath : null,
    mirrorWritable: mirror ? mirror.writable : false,
    mirrorFreeGb: mirror ? mirror.freeGb : null,
    approvedDrives: allOptions,
    snapshots: listDriveSnapshots(),
    releaseVersion: APP_RELEASE_VERSION,
    hostPlatform: process.platform,
    hostName: os.hostname(),
  };
}
