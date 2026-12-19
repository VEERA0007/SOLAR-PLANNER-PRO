import crypto from 'crypto';
import fs from 'fs';
import path from 'path';
import { DatabaseSync } from 'node:sqlite';
import type { Express, Request, Response } from 'express';
import {
  ALL_EMPLOYEE_MODULES,
  type AssignedCustomerPlantSpec,
  type DirectoryCustomerRecord,
  type DirectoryEmployeeRecord,
  type EmployeeModuleKey,
  type ProvisionedCustomerProfile,
  type UserRole,
} from '../types/auth.ts';
import { getActiveDataDir } from './storageDriveConfig.ts';

export type ClientAppId = 'planner' | 'planner-pro';
export type AppScope = 'planner' | 'planner-pro' | 'both';
export type CentralRole = UserRole | 'admin';

export interface CentralUserRecord {
  internalUserId: string;
  mobileNumber: string;
  role: CentralRole;
  appScope: AppScope;
  displayName: string;
  email?: string;
  designation?: string;
  department?: string;
  branch?: string;
  territory?: string;
  allowedModules: EmployeeModuleKey[];
  customerProfile?: ProvisionedCustomerProfile;
  assignedPlant?: AssignedCustomerPlantSpec;
  active: boolean;
  accountVersion: number;
  updatedAtIso: string;
  syncedToCloudVersion: number;
  lastCloudSyncIso?: string | null;
}

export interface CentralAuthConfig {
  dbPath?: string;
  inMemoryDb?: DatabaseSync;
  cloudOtpUrl?: string;
  cloudOtpPublicKey?: string;
  cloudOtpSyncSecret?: string;
  cloudOtpIssuer?: string;
  sessionTtlHours?: number;
  offlineGraceHours?: number;
  nowMs?: () => number;
  fetchImpl?: typeof fetch;
  enableAutoSyncTimer?: boolean;
}

export interface VerifiedProofPayload {
  iss: string;
  aud: ClientAppId;
  sub: string;
  mobile: string;
  accountVersion: number;
  jti: string;
  iat: number;
  exp: number;
}

export interface CentralSessionInfo {
  appId: ClientAppId;
  internalUserId: string;
  role: CentralRole;
  mobileNumber: string;
  displayName: string;
  email?: string;
  designation?: string;
  accountVersion: number;
  allowedModules: EmployeeModuleKey[];
  customerProfile?: ProvisionedCustomerProfile;
  assignedPlant?: AssignedCustomerPlantSpec;
  employeeProfile?: {
    employeeId?: string;
    fullName?: string;
    mobileNumber?: string;
    email?: string;
    designation?: string;
    department?: string;
    branch?: string;
    territory?: string;
  };
  issuedAtMs: number;
  expiresAtMs: number;
  offlineGraceUntilMs: number;
}

const VALID_APPS = new Set<ClientAppId>(['planner', 'planner-pro']);
const VALID_SCOPES = new Set<AppScope>(['planner', 'planner-pro', 'both']);
const VALID_ROLES = new Set<CentralRole>(['customer', 'employee', 'admin']);
const LEGACY_TICKET_HASH_SALT = 'solar_planner_ticket_v1_474531b1';

function normalizeMobile10(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  let digits = raw.replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) digits = digits.slice(2);
  if (digits.length === 11 && digits.startsWith('0')) digits = digits.slice(1);
  return digits.length === 10 ? digits : '';
}

function clampStr(raw: unknown, maxLen: number): string {
  if (typeof raw !== 'string') return '';
  return raw.trim().slice(0, maxLen);
}

function sha256Hex(raw: string): string {
  return crypto.createHash('sha256').update(raw, 'utf8').digest('hex');
}

function computeLegacyTicketHash(role: UserRole, mobile10: string, pin6: string): string {
  const cleanPin = pin6.replace(/\D/g, '').slice(0, 6);
  return sha256Hex(`${role}:${mobile10}:${cleanPin}:${LEGACY_TICKET_HASH_SALT}`);
}

function normalizePem(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return '';
  const withNewlines = trimmed.replace(/\\n/g, '\n');
  if (withNewlines.includes('BEGIN PUBLIC KEY')) {
    return withNewlines;
  }
  const cleanB64 = withNewlines.replace(/\s+/g, '');
  const lines = cleanB64.match(/.{1,64}/g)?.join('\n') || cleanB64;
  return `-----BEGIN PUBLIC KEY-----\n${lines}\n-----END PUBLIC KEY-----`;
}

function scopeIncludesApp(scope: AppScope, appId: ClientAppId): boolean {
  return scope === 'both' || scope === appId;
}

function appsForScope(scope: AppScope): ClientAppId[] {
  return scope === 'both' ? ['planner', 'planner-pro'] : [scope];
}

function safeJsonParse<T>(raw: unknown, fallback: T): T {
  if (typeof raw !== 'string' || !raw.trim()) return fallback;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

export class CentralAuthService {
  private readonly db: DatabaseSync;
  private readonly nowMs: () => number;
  private readonly cloudOtpUrlFn: () => string;
  private readonly cloudOtpPublicKeyFn: () => string;
  private readonly cloudOtpSyncSecretFn: () => string;
  private readonly cloudOtpIssuerFn: () => string;
  private readonly sessionTtlMs: number;
  private readonly offlineGraceMs: number;
  private readonly fetchImpl: typeof fetch;
  private syncTimer: ReturnType<typeof setInterval> | null = null;
  private lastCloudSyncError: string | null = null;
  private lastCloudSyncAtIso: string | null = null;

  constructor(config: CentralAuthConfig = {}) {
    this.nowMs = config.nowMs || (() => Date.now());
    this.cloudOtpUrlFn = () =>
      (config.cloudOtpUrl ?? process.env.CLOUD_OTP_URL ?? '').trim().replace(/\/+$/, '');
    this.cloudOtpPublicKeyFn = () =>
      normalizePem(config.cloudOtpPublicKey ?? process.env.CLOUD_OTP_PUBLIC_KEY ?? '');
    this.cloudOtpSyncSecretFn = () =>
      (config.cloudOtpSyncSecret ?? process.env.CLOUD_OTP_SYNC_SECRET ?? '').trim();
    this.cloudOtpIssuerFn = () =>
      (config.cloudOtpIssuer ?? process.env.CLOUD_OTP_ISSUER ?? 'solar-cloud-otp').trim();

    const sessHours = Number(config.sessionTtlHours ?? process.env.SESSION_TTL_HOURS ?? 168);
    const offlineHours = Number(config.offlineGraceHours ?? process.env.OFFLINE_GRACE_HOURS ?? 24);
    this.sessionTtlMs =
      (Number.isFinite(sessHours) && sessHours > 0 ? sessHours : 168) * 60 * 60 * 1000;
    this.offlineGraceMs =
      (Number.isFinite(offlineHours) && offlineHours > 0 ? offlineHours : 24) * 60 * 60 * 1000;
    this.fetchImpl = config.fetchImpl || fetch;

    if (config.inMemoryDb) {
      this.db = config.inMemoryDb;
    } else {
      const dbPath =
        config.dbPath || path.resolve(getActiveDataDir(), 'solar-central.db');
      fs.mkdirSync(path.dirname(dbPath), { recursive: true });
      this.db = new DatabaseSync(dbPath);
    }

    this.initSchema();
    this.seedDefaultsIfEmpty();

    if (config.enableAutoSyncTimer !== false) {
      this.syncTimer = setInterval(() => {
        void this.flushCloudUserSyncQueue();
      }, 60_000);
      this.syncTimer.unref?.();
    }
  }

  close(): void {
    if (this.syncTimer) {
      clearInterval(this.syncTimer);
      this.syncTimer = null;
    }
    this.db.close();
  }

  private initSchema(): void {
    this.db.exec(`
      PRAGMA journal_mode = WAL;
      PRAGMA foreign_keys = ON;

      CREATE TABLE IF NOT EXISTS users (
        internal_user_id TEXT PRIMARY KEY,
        mobile_number TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('customer', 'employee', 'admin')),
        app_scope TEXT NOT NULL CHECK (app_scope IN ('planner', 'planner-pro', 'both')) DEFAULT 'both',
        display_name TEXT NOT NULL,
        email TEXT,
        designation TEXT,
        department TEXT,
        branch TEXT,
        territory TEXT,
        allowed_modules_json TEXT NOT NULL DEFAULT '[]',
        profile_json TEXT,
        assigned_plant_json TEXT,
        active INTEGER NOT NULL DEFAULT 1,
        deleted INTEGER NOT NULL DEFAULT 0,
        account_version INTEGER NOT NULL DEFAULT 1,
        updated_at_iso TEXT NOT NULL,
        synced_to_cloud_version INTEGER NOT NULL DEFAULT 0,
        last_cloud_sync_iso TEXT,
        UNIQUE(mobile_number, role)
      );

      CREATE INDEX IF NOT EXISTS idx_users_mobile ON users(mobile_number, role, deleted);

      CREATE TABLE IF NOT EXISTS consumed_otp_proofs (
        jti TEXT PRIMARY KEY,
        app_id TEXT NOT NULL CHECK (app_id IN ('planner', 'planner-pro')),
        internal_user_id TEXT NOT NULL,
        expires_at_ms INTEGER NOT NULL,
        consumed_at_ms INTEGER NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_proofs_exp ON consumed_otp_proofs(expires_at_ms);

      CREATE TABLE IF NOT EXISTS app_sessions (
        token_hash TEXT PRIMARY KEY,
        app_id TEXT NOT NULL CHECK (app_id IN ('planner', 'planner-pro')),
        internal_user_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('customer', 'employee', 'admin')),
        mobile_number TEXT NOT NULL,
        account_version INTEGER NOT NULL,
        allowed_modules_json TEXT NOT NULL DEFAULT '[]',
        issued_at_ms INTEGER NOT NULL,
        expires_at_ms INTEGER NOT NULL,
        offline_grace_until_ms INTEGER NOT NULL,
        revoked INTEGER NOT NULL DEFAULT 0,
        device_id TEXT
      );

      CREATE INDEX IF NOT EXISTS idx_sessions_user ON app_sessions(internal_user_id, revoked);

      CREATE TABLE IF NOT EXISTS pending_cloud_user_sync (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        app_id TEXT NOT NULL CHECK (app_id IN ('planner', 'planner-pro')),
        internal_user_id TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('active', 'suspended', 'deleted')),
        mobile_number TEXT NOT NULL,
        account_version INTEGER NOT NULL,
        queued_at_iso TEXT NOT NULL,
        last_error TEXT
      );
    `);
  }

  private seedDefaultsIfEmpty(): void {
    const countRow = this.db
      .prepare('SELECT COUNT(*) AS cnt FROM users')
      .get() as { cnt: number } | undefined;
    if ((countRow?.cnt || 0) > 0) return;

    const nowIso = new Date(this.nowMs()).toISOString();
    this.upsertUser({
      internalUserId: 'usr_cust_9052840543',
      mobileNumber: '9052840543',
      role: 'customer',
      appScope: 'both',
      displayName: 'Solar Customer',
      allowedModules: [],
      active: true,
      updatedAtIso: nowIso,
    });
    this.upsertUser({
      internalUserId: 'usr_emp_9533334645',
      mobileNumber: '9533334645',
      role: 'employee',
      appScope: 'both',
      displayName: 'Veera Prasad',
      email: 'testing@gmial.com',
      designation: 'Sales Manager',
      department: 'Solar EPC & Sales',
      branch: 'Hyderabad',
      territory: 'Telangana & Andhra Pradesh',
      allowedModules: [...ALL_EMPLOYEE_MODULES],
      active: true,
      updatedAtIso: nowIso,
    });
    this.upsertUser({
      internalUserId: 'usr_admin_9999999999',
      mobileNumber: '9999999999',
      role: 'admin',
      appScope: 'both',
      displayName: 'System Administrator',
      designation: 'System Administrator',
      department: 'Administration',
      allowedModules: [...ALL_EMPLOYEE_MODULES],
      active: true,
      updatedAtIso: nowIso,
    });
  }

  /**
   * Migrates existing JSON directory accounts from both apps into the unified SQLite DB
   * without erasing newer records or resetting versions needlessly.
   */
  migrateFromLegacyFiles(dataDirs: string[]): { imported: number } {
    let imported = 0;
    const nowIso = new Date(this.nowMs()).toISOString();

    for (const dir of dataDirs) {
      if (!dir) continue;
      // 1. Solar Planner local-solar-directory.json
      const spPath = path.join(dir, 'local-solar-directory.json');
      if (fs.existsSync(spPath)) {
        try {
          const raw = JSON.parse(fs.readFileSync(spPath, 'utf8')) as {
            customers?: Record<string, DirectoryCustomerRecord>;
            employees?: Record<string, DirectoryEmployeeRecord>;
          };
          for (const cust of Object.values(raw.customers || {})) {
            const mob = normalizeMobile10(cust.mobileNumber);
            if (!mob) continue;
            const existing = this.getUserByMobileAndRole(mob, 'customer');
            if (!existing) {
              this.upsertUser({
                internalUserId: `usr_cust_${mob}`,
                mobileNumber: mob,
                role: 'customer',
                appScope: 'both',
                displayName: clampStr(cust.displayName, 120) || 'Solar Customer',
                email: cust.email,
                customerProfile: {
                  customerName: cust.displayName,
                  mobileNumber: mob,
                  email: cust.email,
                  city: cust.city,
                  state: cust.state,
                  address: cust.address,
                  discomName: cust.discomName,
                  consumerNumber: cust.consumerNumber,
                  installationDate: cust.installationDate,
                  panelBrand: cust.panelBrand,
                  inverterModel: cust.inverterModel,
                  warrantyYears: cust.warrantyYears,
                  phaseType: cust.phaseType,
                  tariffCategory: cust.tariffCategory,
                  systemCapacityKwp: cust.assignedPlant?.installedCapacityKwp,
                },
                assignedPlant: cust.assignedPlant,
                allowedModules: [],
                active: Boolean(cust.active),
                updatedAtIso: cust.updatedAtIso || nowIso,
              });
              imported += 1;
            }
          }
          for (const emp of Object.values(raw.employees || {})) {
            const mob = normalizeMobile10(emp.mobileNumber);
            if (!mob) continue;
            const existing = this.getUserByMobileAndRole(mob, 'employee');
            if (!existing) {
              this.upsertUser({
                internalUserId: `usr_emp_${mob}`,
                mobileNumber: mob,
                role: 'employee',
                appScope: 'both',
                displayName: clampStr(emp.fullName, 120) || 'Solar Employee',
                email: emp.email,
                designation: emp.designation,
                department: emp.department,
                branch: emp.branch,
                territory: emp.territory,
                allowedModules: Array.isArray(emp.allowedModules)
                  ? emp.allowedModules
                  : [...ALL_EMPLOYEE_MODULES],
                active: Boolean(emp.active),
                updatedAtIso: emp.updatedAtIso || nowIso,
              });
              imported += 1;
            }
          }
        } catch {
          // Skip malformed legacy JSON silently
        }
      }

      // 2. Solar Planner Pro flutter-directory.json
      const proPath = path.join(dir, 'flutter-directory.json');
      if (fs.existsSync(proPath)) {
        try {
          const rows = JSON.parse(fs.readFileSync(proPath, 'utf8'));
          if (Array.isArray(rows)) {
            for (const item of rows) {
              if (!item || typeof item !== 'object') continue;
              const rec = item as Record<string, unknown>;
              const mob = normalizeMobile10(rec.mobile ?? rec.phone);
              if (!mob) continue;
              const rawRole = String(rec.role || 'customer').toLowerCase();
              const role: CentralRole =
                rawRole === 'admin' ? 'admin' : rawRole === 'employee' ? 'employee' : 'customer';
              const existing = this.getUserByMobileAndRole(mob, role);
              if (!existing) {
                this.upsertUser({
                  internalUserId: clampStr(rec.id, 96) || `usr_${role}_${mob}`,
                  mobileNumber: mob,
                  role,
                  appScope: 'planner-pro',
                  displayName: clampStr(rec.name, 120) || 'Solar User',
                  email: clampStr(rec.email, 120) || undefined,
                  designation: clampStr(rec.designation, 80) || undefined,
                  department: clampStr(rec.department, 80) || undefined,
                  branch: clampStr(rec.branch, 80) || undefined,
                  allowedModules: Array.isArray(rec.allowedModules)
                    ? (rec.allowedModules as EmployeeModuleKey[])
                    : [...ALL_EMPLOYEE_MODULES],
                  active: rec.active === undefined ? true : Boolean(rec.active),
                  updatedAtIso: clampStr(rec.updatedAt, 40) || nowIso,
                });
                imported += 1;
              } else if (existing.appScope === 'planner') {
                // Account exists in both legacy directories -> grant both scopes
                this.upsertUser({ ...existing, appScope: 'both' });
              }
            }
          }
        } catch {
          // Skip malformed legacy Pro directory
        }
      }
    }

    return { imported };
  }

  private rowToUser(row: Record<string, unknown>): CentralUserRecord {
    return {
      internalUserId: String(row.internal_user_id),
      mobileNumber: String(row.mobile_number),
      role: String(row.role) as CentralRole,
      appScope: String(row.app_scope) as AppScope,
      displayName: String(row.display_name),
      email: typeof row.email === 'string' && row.email ? row.email : undefined,
      designation: typeof row.designation === 'string' && row.designation ? row.designation : undefined,
      department: typeof row.department === 'string' && row.department ? row.department : undefined,
      branch: typeof row.branch === 'string' && row.branch ? row.branch : undefined,
      territory: typeof row.territory === 'string' && row.territory ? row.territory : undefined,
      allowedModules: safeJsonParse<EmployeeModuleKey[]>(row.allowed_modules_json, []),
      customerProfile: safeJsonParse<ProvisionedCustomerProfile | undefined>(
        row.profile_json,
        undefined
      ),
      assignedPlant: safeJsonParse<AssignedCustomerPlantSpec | undefined>(
        row.assigned_plant_json,
        undefined
      ),
      active: Number(row.active) === 1 && Number(row.deleted) !== 1,
      accountVersion: Number(row.account_version) || 1,
      updatedAtIso: String(row.updated_at_iso),
      syncedToCloudVersion: Number(row.synced_to_cloud_version) || 0,
      lastCloudSyncIso: typeof row.last_cloud_sync_iso === 'string' ? row.last_cloud_sync_iso : null,
    };
  }

  listUsers(): CentralUserRecord[] {
    const rows = this.db
      .prepare('SELECT * FROM users WHERE deleted = 0 ORDER BY updated_at_iso DESC')
      .all() as Array<Record<string, unknown>>;
    return rows.map((r) => this.rowToUser(r));
  }

  getUserById(internalUserId: string): CentralUserRecord | null {
    const row = this.db
      .prepare('SELECT * FROM users WHERE internal_user_id = ? AND deleted = 0')
      .get(internalUserId) as Record<string, unknown> | undefined;
    return row ? this.rowToUser(row) : null;
  }

  getUserByMobileAndRole(mobile10: string, role: CentralRole): CentralUserRecord | null {
    const row = this.db
      .prepare('SELECT * FROM users WHERE mobile_number = ? AND role = ? AND deleted = 0')
      .get(mobile10, role) as Record<string, unknown> | undefined;
    return row ? this.rowToUser(row) : null;
  }

  /**
   * Authoritative user create/update on the Windows laptop.
   * Handles new registrations, mobile number changes, suspensions, and appScope changes,
   * automatically incrementing account_version and queueing D1 eligibility sync.
   */
  upsertUser(input: {
    internalUserId?: string;
    mobileNumber: string;
    role: CentralRole;
    appScope: AppScope;
    displayName: string;
    email?: string;
    designation?: string;
    department?: string;
    branch?: string;
    territory?: string;
    allowedModules?: EmployeeModuleKey[];
    customerProfile?: ProvisionedCustomerProfile;
    assignedPlant?: AssignedCustomerPlantSpec;
    active: boolean;
    updatedAtIso?: string;
  }): CentralUserRecord {
    const mobile = normalizeMobile10(input.mobileNumber);
    if (!mobile) {
      throw new Error('A valid 10-digit Indian mobile number is required.');
    }
    const role: CentralRole = VALID_ROLES.has(input.role) ? input.role : 'customer';
    const appScope: AppScope = VALID_SCOPES.has(input.appScope) ? input.appScope : 'both';
    const nowIso = input.updatedAtIso || new Date(this.nowMs()).toISOString();

    const byId = input.internalUserId
      ? (this.db
          .prepare('SELECT * FROM users WHERE internal_user_id = ?')
          .get(input.internalUserId) as Record<string, unknown> | undefined)
      : undefined;
    const byMobRole = !byId
      ? (this.db
          .prepare('SELECT * FROM users WHERE mobile_number = ? AND role = ?')
          .get(mobile, role) as Record<string, unknown> | undefined)
      : undefined;
    const prevRow = byId || byMobRole;
    const prevUser = prevRow ? this.rowToUser(prevRow) : null;

    const internalUserId =
      prevUser?.internalUserId ||
      clampStr(input.internalUserId, 96) ||
      `usr_${role}_${mobile}`;

    const nextVersion = prevUser ? prevUser.accountVersion + 1 : 1;
    const modulesJson = JSON.stringify(
      Array.isArray(input.allowedModules)
        ? input.allowedModules
        : prevUser?.allowedModules || (role === 'customer' ? [] : [...ALL_EMPLOYEE_MODULES])
    );
    const profileJson = input.customerProfile
      ? JSON.stringify(input.customerProfile)
      : prevUser?.customerProfile
      ? JSON.stringify(prevUser.customerProfile)
      : null;
    const plantJson = input.assignedPlant
      ? JSON.stringify(input.assignedPlant)
      : prevUser?.assignedPlant
      ? JSON.stringify(prevUser.assignedPlant)
      : null;

    this.db
      .prepare(
        `INSERT INTO users (
           internal_user_id, mobile_number, role, app_scope, display_name,
           email, designation, department, branch, territory,
           allowed_modules_json, profile_json, assigned_plant_json,
           active, deleted, account_version, updated_at_iso, synced_to_cloud_version
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, 0)
         ON CONFLICT(internal_user_id) DO UPDATE SET
           mobile_number = excluded.mobile_number,
           role = excluded.role,
           app_scope = excluded.app_scope,
           display_name = excluded.display_name,
           email = excluded.email,
           designation = excluded.designation,
           department = excluded.department,
           branch = excluded.branch,
           territory = excluded.territory,
           allowed_modules_json = excluded.allowed_modules_json,
           profile_json = excluded.profile_json,
           assigned_plant_json = excluded.assigned_plant_json,
           active = excluded.active,
           deleted = 0,
           account_version = excluded.account_version,
           updated_at_iso = excluded.updated_at_iso`
      )
      .run(
        internalUserId,
        mobile,
        role,
        appScope,
        clampStr(input.displayName, 120) || 'Solar User',
        input.email ?? prevUser?.email ?? null,
        input.designation ?? prevUser?.designation ?? null,
        input.department ?? prevUser?.department ?? null,
        input.branch ?? prevUser?.branch ?? null,
        input.territory ?? prevUser?.territory ?? null,
        modulesJson,
        profileJson,
        plantJson,
        input.active ? 1 : 0,
        nextVersion,
        nowIso
      );

    // Revoke existing sessions if user suspended or mobile changed
    if (prevUser && (!input.active || prevUser.mobileNumber !== mobile)) {
      this.db
        .prepare('UPDATE app_sessions SET revoked = 1 WHERE internal_user_id = ?')
        .run(internalUserId);
    }

    // Queue D1 sync for authorized apps, plus suspend removed apps if scope shrunk
    const allApps: ClientAppId[] = ['planner', 'planner-pro'];
    for (const appId of allApps) {
      const authorized = input.active && scopeIncludesApp(appScope, appId);
      const wasAuthorized = prevUser ? scopeIncludesApp(prevUser.appScope, appId) : false;
      if (authorized || wasAuthorized || !prevUser) {
        this.enqueueCloudSync({
          appId,
          internalUserId,
          status: authorized ? 'active' : 'suspended',
          mobileNumber: mobile,
          accountVersion: nextVersion,
          queuedAtIso: nowIso,
        });
      }
    }

    return this.getUserById(internalUserId)!;
  }

  deleteUser(internalUserId: string): boolean {
    const existing = this.getUserById(internalUserId);
    if (!existing) return false;
    const nextVersion = existing.accountVersion + 1;
    const nowIso = new Date(this.nowMs()).toISOString();

    this.db
      .prepare(
        `UPDATE users SET active = 0, deleted = 1, account_version = ?, updated_at_iso = ?
         WHERE internal_user_id = ?`
      )
      .run(nextVersion, nowIso, internalUserId);

    this.db
      .prepare('UPDATE app_sessions SET revoked = 1 WHERE internal_user_id = ?')
      .run(internalUserId);

    for (const appId of appsForScope(existing.appScope)) {
      this.enqueueCloudSync({
        appId,
        internalUserId,
        status: 'deleted',
        mobileNumber: existing.mobileNumber,
        accountVersion: nextVersion,
        queuedAtIso: nowIso,
      });
    }
    return true;
  }

  private enqueueCloudSync(item: {
    appId: ClientAppId;
    internalUserId: string;
    status: 'active' | 'suspended' | 'deleted';
    mobileNumber: string;
    accountVersion: number;
    queuedAtIso: string;
  }): void {
    // Deduplicate pending rows for same (appId, internalUserId)
    this.db
      .prepare('DELETE FROM pending_cloud_user_sync WHERE app_id = ? AND internal_user_id = ?')
      .run(item.appId, item.internalUserId);

    this.db
      .prepare(
        `INSERT INTO pending_cloud_user_sync
         (app_id, internal_user_id, status, mobile_number, account_version, queued_at_iso)
         VALUES (?, ?, ?, ?, ?, ?)`
      )
      .run(
        item.appId,
        item.internalUserId,
        item.status,
        item.mobileNumber,
        item.accountVersion,
        item.queuedAtIso
      );
  }

  getPendingCloudSyncCount(): number {
    const row = this.db
      .prepare('SELECT COUNT(*) AS cnt FROM pending_cloud_user_sync')
      .get() as { cnt: number } | undefined;
    return row?.cnt || 0;
  }

  getSyncStatusSummary() {
    const users = this.listUsers();
    return {
      totalActiveUsers: users.filter((u) => u.active).length,
      totalSuspendedUsers: users.filter((u) => !u.active).length,
      pendingCloudSyncCount: this.getPendingCloudSyncCount(),
      cloudOtpConfigured: Boolean(this.cloudOtpUrlFn() && this.cloudOtpSyncSecretFn()),
      publicKeyConfigured: Boolean(this.cloudOtpPublicKeyFn()),
      lastCloudSyncAtIso: this.lastCloudSyncAtIso,
      lastCloudSyncError: this.lastCloudSyncError,
      sessionTtlHours: Math.round(this.sessionTtlMs / (60 * 60 * 1000)),
      offlineGraceHours: Math.round(this.offlineGraceMs / (60 * 60 * 1000)),
    };
  }

  async flushCloudUserSyncQueue(forceFull = false): Promise<{
    ok: boolean;
    synced: number;
    pending: number;
    error?: string;
  }> {
    const baseUrl = this.cloudOtpUrlFn();
    const secret = this.cloudOtpSyncSecretFn();
    if (!baseUrl || !secret) {
      return {
        ok: false,
        synced: 0,
        pending: this.getPendingCloudSyncCount(),
        error: 'CLOUD_OTP_URL or CLOUD_OTP_SYNC_SECRET not configured.',
      };
    }

    if (forceFull) {
      const nowIso = new Date(this.nowMs()).toISOString();
      const rows = this.db
        .prepare('SELECT * FROM users')
        .all() as Array<Record<string, unknown>>;
      for (const r of rows) {
        const u = this.rowToUser(r);
        const deleted = Number(r.deleted) === 1;
        for (const appId of ['planner', 'planner-pro'] as ClientAppId[]) {
          const status: 'active' | 'suspended' | 'deleted' = deleted
            ? 'deleted'
            : u.active && scopeIncludesApp(u.appScope, appId)
            ? 'active'
            : 'suspended';
          this.enqueueCloudSync({
            appId,
            internalUserId: u.internalUserId,
            status,
            mobileNumber: u.mobileNumber,
            accountVersion: u.accountVersion,
            queuedAtIso: nowIso,
          });
        }
      }
    }

    const pending = this.db
      .prepare('SELECT * FROM pending_cloud_user_sync ORDER BY id ASC LIMIT 1000')
      .all() as Array<{
      id: number;
      app_id: ClientAppId;
      internal_user_id: string;
      status: 'active' | 'suspended' | 'deleted';
      mobile_number: string;
      account_version: number;
    }>;

    if (pending.length === 0) {
      return { ok: true, synced: 0, pending: 0 };
    }

    try {
      const resp = await this.fetchImpl(`${baseUrl}/internal/sync-users`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${secret}`,
        },
        body: JSON.stringify({
          users: pending.map((p) => ({
            appId: p.app_id,
            internalUserId: p.internal_user_id,
            mobileNumber: p.mobile_number,
            status: p.status,
            accountVersion: p.account_version,
          })),
        }),
      });

      if (!resp.ok) {
        const msg = `Cloud OTP sync failed (HTTP ${resp.status}).`;
        this.lastCloudSyncError = msg;
        return { ok: false, synced: 0, pending: pending.length, error: msg };
      }

      const maxId = pending[pending.length - 1].id;
      const nowIso = new Date(this.nowMs()).toISOString();
      this.db.exec('BEGIN IMMEDIATE');
      try {
        this.db.prepare('DELETE FROM pending_cloud_user_sync WHERE id <= ?').run(maxId);
        const upd = this.db.prepare(
          `UPDATE users
           SET synced_to_cloud_version = MAX(synced_to_cloud_version, ?),
               last_cloud_sync_iso = ?
           WHERE internal_user_id = ?`
        );
        for (const p of pending) {
          upd.run(p.account_version, nowIso, p.internal_user_id);
        }
        this.db.exec('COMMIT');
      } catch (e) {
        this.db.exec('ROLLBACK');
        throw e;
      }

      this.lastCloudSyncError = null;
      this.lastCloudSyncAtIso = nowIso;
      return {
        ok: true,
        synced: pending.length,
        pending: this.getPendingCloudSyncCount(),
      };
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Cloud OTP endpoint unreachable.';
      this.lastCloudSyncError = msg;
      return { ok: false, synced: 0, pending: pending.length, error: msg };
    }
  }

  /**
   * Verifies Ed25519 signature, issuer, audience, expiry, single-use jti, and authorizes
   * against authoritative laptop user records + role + appScope.
   */
  exchangeSignedOtpProof(params: {
    appId: unknown;
    proof: unknown;
    requestedRole?: unknown;
    deviceId?: unknown;
  }):
    | {
        ok: true;
        sessionToken: string;
        session: CentralSessionInfo;
        legacyTicketHash?: string;
      }
    | { ok: false; status: number; error: string } {
    const appId = typeof params.appId === 'string' ? params.appId.trim() : '';
    if (!VALID_APPS.has(appId as ClientAppId)) {
      return { ok: false, status: 400, error: 'Invalid application identifier.' };
    }
    const typedAppId = appId as ClientAppId;
    const proof = typeof params.proof === 'string' ? params.proof.trim() : '';
    if (!proof || proof.split('.').length !== 3) {
      return { ok: false, status: 401, error: 'Invalid OTP authentication proof format.' };
    }

    const publicKeyPem = this.cloudOtpPublicKeyFn();
    if (!publicKeyPem) {
      return {
        ok: false,
        status: 503,
        error: 'Laptop server CLOUD_OTP_PUBLIC_KEY is not configured.',
      };
    }

    const [hPart, pPart, sPart] = proof.split('.');
    let header: { alg?: string; typ?: string };
    let claims: VerifiedProofPayload;
    try {
      header = JSON.parse(Buffer.from(hPart, 'base64url').toString('utf8')) as {
        alg?: string;
        typ?: string;
      };
      claims = JSON.parse(
        Buffer.from(pPart, 'base64url').toString('utf8')
      ) as VerifiedProofPayload;
    } catch {
      return { ok: false, status: 401, error: 'Malformed OTP proof payload.' };
    }

    if (header.alg !== 'EdDSA') {
      return { ok: false, status: 401, error: 'Unsupported OTP proof signing algorithm.' };
    }

    let sigOk = false;
    try {
      const signingInput = Buffer.from(`${hPart}.${pPart}`, 'utf8');
      const signature = Buffer.from(sPart, 'base64url');
      sigOk = crypto.verify(null, signingInput, publicKeyPem, signature);
    } catch {
      sigOk = false;
    }
    if (!sigOk) {
      return { ok: false, status: 401, error: 'OTP proof signature verification failed.' };
    }

    const nowMs = this.nowMs();
    const nowSec = Math.floor(nowMs / 1000);
    if (claims.iss !== this.cloudOtpIssuerFn()) {
      return { ok: false, status: 401, error: 'Untrusted OTP proof issuer.' };
    }
    if (claims.aud !== typedAppId) {
      return { ok: false, status: 403, error: 'OTP proof audience does not match this application.' };
    }
    if (!Number.isFinite(claims.exp) || claims.exp <= nowSec || !Number.isFinite(claims.iat) || claims.iat > nowSec + 60) {
      return { ok: false, status: 401, error: 'OTP authentication proof has expired.' };
    }
    const mobile = normalizeMobile10(claims.mobile);
    const jti = clampStr(claims.jti, 128);
    const sub = clampStr(claims.sub, 128);
    if (!mobile || !jti || !sub) {
      return { ok: false, status: 401, error: 'Incomplete OTP proof claims.' };
    }

    // Look up authoritative user in laptop SQLite DB BEFORE consuming jti?
    // Consuming jti immediately prevents proof replay attacks on every verified proof!
    try {
      this.db.exec('BEGIN IMMEDIATE');
      const existingJti = this.db
        .prepare('SELECT jti FROM consumed_otp_proofs WHERE jti = ?')
        .get(jti);
      if (existingJti) {
        this.db.exec('ROLLBACK');
        return { ok: false, status: 401, error: 'OTP authentication proof has already been used.' };
      }
      this.db
        .prepare(
          `INSERT INTO consumed_otp_proofs (jti, app_id, internal_user_id, expires_at_ms, consumed_at_ms)
           VALUES (?, ?, ?, ?, ?)`
        )
        .run(jti, typedAppId, sub, claims.exp * 1000, nowMs);
      this.db.exec('COMMIT');
    } catch {
      try {
        this.db.exec('ROLLBACK');
      } catch {
        // Ignore rollback failure
      }
      return { ok: false, status: 401, error: 'Unable to validate single-use OTP proof.' };
    }

    // Look up authoritative user in main laptop DB (never trust OTP roles)
    let user = this.getUserById(sub);
    if (!user && typeof params.requestedRole === 'string' && VALID_ROLES.has(params.requestedRole as CentralRole)) {
      user = this.getUserByMobileAndRole(mobile, params.requestedRole as CentralRole);
    }
    if (!user) {
      return {
        ok: false,
        status: 403,
        error: 'Account not found in main laptop database. Contact your Administrator.',
      };
    }
    if (!user.active) {
      return {
        ok: false,
        status: 403,
        error: 'This account is suspended or deactivated on the main server.',
      };
    }
    if (user.mobileNumber !== mobile) {
      // Cloud registry had a stale mobile number -> re-queue cloud sync
      this.enqueueCloudSync({
        appId: typedAppId,
        internalUserId: user.internalUserId,
        status: user.active && scopeIncludesApp(user.appScope, typedAppId) ? 'active' : 'suspended',
        mobileNumber: user.mobileNumber,
        accountVersion: user.accountVersion,
        queuedAtIso: new Date(nowMs).toISOString(),
      });
      return {
        ok: false,
        status: 401,
        error: 'Registered mobile number changed on laptop server. Please request a fresh OTP.',
      };
    }
    if (!scopeIncludesApp(user.appScope, typedAppId)) {
      return {
        ok: false,
        status: 403,
        error: `This account is not enabled for ${typedAppId === 'planner-pro' ? 'Solar Planner Pro' : 'Solar Planner'}.`,
      };
    }
    if (
      typeof params.requestedRole === 'string' &&
      VALID_ROLES.has(params.requestedRole as CentralRole) &&
      user.role !== params.requestedRole
    ) {
      return {
        ok: false,
        status: 403,
        error: `This mobile number is registered as ${user.role}. Please select the matching role tab.`,
      };
    }

    const sessionToken = crypto.randomBytes(32).toString('base64url');
    const tokenHash = sha256Hex(sessionToken);
    const expiresAtMs = nowMs + this.sessionTtlMs;
    const offlineGraceUntilMs = nowMs + this.offlineGraceMs;
    const deviceId = clampStr(params.deviceId, 80) || null;

    this.db
      .prepare(
        `INSERT INTO app_sessions (
           token_hash, app_id, internal_user_id, role, mobile_number,
           account_version, allowed_modules_json, issued_at_ms,
           expires_at_ms, offline_grace_until_ms, revoked, device_id
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)`
      )
      .run(
        tokenHash,
        typedAppId,
        user.internalUserId,
        user.role,
        user.mobileNumber,
        user.accountVersion,
        JSON.stringify(user.allowedModules),
        nowMs,
        expiresAtMs,
        offlineGraceUntilMs,
        deviceId
      );

    // Opportunistic purge of expired jti rows
    this.db.prepare('DELETE FROM consumed_otp_proofs WHERE expires_at_ms < ?').run(nowMs);

    const session: CentralSessionInfo = {
      appId: typedAppId,
      internalUserId: user.internalUserId,
      role: user.role,
      mobileNumber: user.mobileNumber,
      displayName: user.displayName,
      email: user.email,
      designation: user.designation,
      accountVersion: user.accountVersion,
      allowedModules: user.allowedModules,
      customerProfile: user.customerProfile,
      assignedPlant: user.assignedPlant,
      employeeProfile:
        user.role === 'employee'
          ? {
              employeeId: `EMP-SOL-${user.mobileNumber.slice(-4)}`,
              fullName: user.displayName,
              mobileNumber: user.mobileNumber,
              email: user.email,
              designation: user.designation,
              department: user.department,
              branch: user.branch,
              territory: user.territory,
            }
          : undefined,
      issuedAtMs: nowMs,
      expiresAtMs,
      offlineGraceUntilMs,
    };

    const legacyTicketHash =
      user.role === 'customer' || user.role === 'employee'
        ? computeLegacyTicketHash(user.role, user.mobileNumber, user.mobileNumber.slice(-6))
        : undefined;

    return { ok: true, sessionToken, session, legacyTicketHash };
  }

  validateSessionToken(
    sessionToken: string,
    appId: ClientAppId
  ): { ok: true; session: CentralSessionInfo } | { ok: false; status: number; error: string } {
    const cleanToken = (sessionToken || '').trim();
    if (cleanToken.length < 32 || !VALID_APPS.has(appId)) {
      return { ok: false, status: 401, error: 'Missing or invalid session token.' };
    }

    const tokenHash = sha256Hex(cleanToken);
    const sessRow = this.db
      .prepare('SELECT * FROM app_sessions WHERE token_hash = ?')
      .get(tokenHash) as Record<string, unknown> | undefined;

    if (!sessRow) {
      return { ok: false, status: 401, error: 'Session not found.' };
    }
    if (String(sessRow.app_id) !== appId) {
      return {
        ok: false,
        status: 403,
        error: 'Session token belongs to a different application and cannot cross-authenticate.',
      };
    }

    const nowMs = this.nowMs();
    if (Number(sessRow.revoked) === 1 || Number(sessRow.expires_at_ms) <= nowMs) {
      return { ok: false, status: 401, error: 'Session expired or revoked.' };
    }

    const user = this.getUserById(String(sessRow.internal_user_id));
    if (!user || !user.active || !scopeIncludesApp(user.appScope, appId)) {
      return { ok: false, status: 403, error: 'Account is suspended or removed from this app.' };
    }
    if (
      user.mobileNumber !== String(sessRow.mobile_number) ||
      user.accountVersion !== Number(sessRow.account_version)
    ) {
      return {
        ok: false,
        status: 401,
        error: 'Account credentials changed on laptop server. Please sign in again.',
      };
    }

    const nextOfflineGrace = nowMs + this.offlineGraceMs;
    this.db
      .prepare('UPDATE app_sessions SET offline_grace_until_ms = ? WHERE token_hash = ?')
      .run(nextOfflineGrace, tokenHash);

    return {
      ok: true,
      session: {
        appId,
        internalUserId: user.internalUserId,
        role: user.role,
        mobileNumber: user.mobileNumber,
        displayName: user.displayName,
        email: user.email,
        designation: user.designation,
        accountVersion: user.accountVersion,
        allowedModules: user.allowedModules,
        customerProfile: user.customerProfile,
        assignedPlant: user.assignedPlant,
        employeeProfile:
          user.role === 'employee'
            ? {
                employeeId: `EMP-SOL-${user.mobileNumber.slice(-4)}`,
                fullName: user.displayName,
                mobileNumber: user.mobileNumber,
                email: user.email,
                designation: user.designation,
                department: user.department,
                branch: user.branch,
                territory: user.territory,
              }
            : undefined,
        issuedAtMs: Number(sessRow.issued_at_ms),
        expiresAtMs: Number(sessRow.expires_at_ms),
        offlineGraceUntilMs: nextOfflineGrace,
      },
    };
  }

  revokeSessionToken(sessionToken: string): void {
    const clean = (sessionToken || '').trim();
    if (!clean) return;
    this.db
      .prepare('UPDATE app_sessions SET revoked = 1 WHERE token_hash = ?')
      .run(sha256Hex(clean));
  }
}

let singletonInstance: CentralAuthService | null = null;

export function getCentralAuthService(extraDataDirs: string[] = []): CentralAuthService {
  if (!singletonInstance) {
    singletonInstance = new CentralAuthService();
    const activeDir = getActiveDataDir();
    singletonInstance.migrateFromLegacyFiles([activeDir, ...extraDataDirs]);
    // Best-effort startup sync if Cloud OTP env is configured
    void singletonInstance.flushCloudUserSyncQueue();
  }
  return singletonInstance;
}

function extractBearer(req: Request): string {
  const h = req.headers.authorization || '';
  return h.startsWith('Bearer ') ? h.slice(7).trim() : '';
}

export function resolveCentralSessionFromRequest(req: Request): CentralSessionInfo | null {
  if (!singletonInstance) return null;
  const token = extractBearer(req);
  if (!token) return null;
  const appHeader = String(req.headers['x-app-id'] || '').trim();
  const appId: ClientAppId = appHeader === 'planner-pro' ? 'planner-pro' : 'planner';
  const check = singletonInstance.validateSessionToken(token, appId);
  return check.ok ? check.session : null;
}

export function registerCentralAuthRoutes(
  app: Express,
  options: {
    verifyLocalAdminBearer: (req: Request) => string | null;
    extraLegacyDataDirs?: string[];
  }
): CentralAuthService {
  const authService = getCentralAuthService(options.extraLegacyDataDirs || []);

  const isAuthorizedAdmin = (req: Request): boolean => {
    if (options.verifyLocalAdminBearer(req)) return true;
    const session = resolveCentralSessionFromRequest(req);
    return Boolean(session && session.role === 'admin');
  };

  // Offline policy & capabilities (zero PII)
  app.get('/api/auth/offline-policy', (_req: Request, res: Response) => {
    const s = authService.getSyncStatusSummary();
    res.json({
      ok: true,
      sessionTtlHours: s.sessionTtlHours,
      offlineGraceHours: s.offlineGraceHours,
      cloudOtpConfigured: s.cloudOtpConfigured,
      publicKeyConfigured: s.publicKeyConfigured,
      serverTimeIso: new Date().toISOString(),
    });
  });

  // Exchange Cloud OTP Ed25519 proof for authoritative app-isolated laptop session
  app.post('/api/auth/otp-exchange', (req: Request, res: Response) => {
    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const result = authService.exchangeSignedOtpProof({
      appId: body.appId ?? req.headers['x-app-id'],
      proof: body.proof,
      requestedRole: body.role,
      deviceId: body.deviceId,
    });
    if (!result.ok) {
      res.status(result.status).json({ ok: false, error: result.error });
      return;
    }
    res.json({
      ok: true,
      appId: result.session.appId,
      sessionToken: result.sessionToken,
      session: result.session,
      legacyTicketHash: result.legacyTicketHash,
    });
  });

  // Revalidate active session against authoritative laptop DB & enforce cross-app isolation
  app.post('/api/auth/session/validate', (req: Request, res: Response) => {
    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const rawApp = typeof body.appId === 'string' ? body.appId : String(req.headers['x-app-id'] || '');
    const appId = rawApp.trim() as ClientAppId;
    const token = extractBearer(req) || (typeof body.sessionToken === 'string' ? body.sessionToken : '');
    const check = authService.validateSessionToken(token, appId);
    if (!check.ok) {
      res.status(check.status).json({ ok: false, error: check.error });
      return;
    }
    res.json({ ok: true, session: check.session });
  });

  app.post('/api/auth/logout', (req: Request, res: Response) => {
    const token = extractBearer(req);
    if (token) authService.revokeSessionToken(token);
    res.json({ ok: true });
  });

  // Admin: inspect central user registry & Cloudflare D1 sync state
  app.get('/api/central-auth/sync-status', (req: Request, res: Response) => {
    if (!isAuthorizedAdmin(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    res.json({ ok: true, status: authService.getSyncStatusSummary() });
  });

  app.get('/api/central-auth/users', (req: Request, res: Response) => {
    if (!isAuthorizedAdmin(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    res.json({ ok: true, users: authService.listUsers() });
  });

  app.post('/api/central-auth/users', async (req: Request, res: Response) => {
    if (!isAuthorizedAdmin(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    try {
      const b = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<string, unknown>;
      const user = authService.upsertUser({
        internalUserId: typeof b.internalUserId === 'string' ? b.internalUserId : undefined,
        mobileNumber: String(b.mobileNumber || ''),
        role: (b.role as CentralRole) || 'customer',
        appScope: (b.appScope as AppScope) || 'both',
        displayName: String(b.displayName || 'Solar User'),
        email: typeof b.email === 'string' ? b.email : undefined,
        designation: typeof b.designation === 'string' ? b.designation : undefined,
        department: typeof b.department === 'string' ? b.department : undefined,
        branch: typeof b.branch === 'string' ? b.branch : undefined,
        territory: typeof b.territory === 'string' ? b.territory : undefined,
        allowedModules: Array.isArray(b.allowedModules)
          ? (b.allowedModules as EmployeeModuleKey[])
          : undefined,
        active: b.active === undefined ? true : Boolean(b.active),
      });
      const syncResult = await authService.flushCloudUserSyncQueue();
      res.json({ ok: true, user, cloudSync: syncResult });
    } catch (err) {
      res.status(400).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Unable to save user.',
      });
    }
  });

  app.delete('/api/central-auth/users/:internalUserId', async (req: Request, res: Response) => {
    if (!isAuthorizedAdmin(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    const deleted = authService.deleteUser(String(req.params.internalUserId || ''));
    const syncResult = await authService.flushCloudUserSyncQueue();
    res.json({ ok: true, deleted, cloudSync: syncResult });
  });

  app.post('/api/central-auth/sync-now', async (req: Request, res: Response) => {
    if (!isAuthorizedAdmin(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    const forceFull = Boolean(req.body?.forceFull);
    const syncResult = await authService.flushCloudUserSyncQueue(forceFull);
    res.json({
      ...syncResult,
      status: authService.getSyncStatusSummary(),
    });
  });

  // Flutter Admin Portal compatibility routes — unified with central SQLite DB & D1 sync queue
  const getFlutterDirPath = () => path.resolve(getActiveDataDir(), 'flutter-directory.json');
  const readFlutterDirectory = (): Array<Record<string, unknown>> => {
    try {
      const fp = getFlutterDirPath();
      if (!fs.existsSync(fp)) return [];
      const raw = JSON.parse(fs.readFileSync(fp, 'utf8'));
      return Array.isArray(raw) ? raw : [];
    } catch {
      return [];
    }
  };
  const writeFlutterDirectory = (rows: Array<Record<string, unknown>>) => {
    const fp = getFlutterDirPath();
    fs.mkdirSync(path.dirname(fp), { recursive: true });
    fs.writeFileSync(fp, JSON.stringify(rows, null, 2), 'utf8');
  };

  app.get('/api/local-directory', (_req: Request, res: Response) => {
    const jsonRows = readFlutterDirectory();
    const centralUsers = authService.listUsers();
    const byKey = new Map<string, Record<string, unknown>>();
    for (const u of centralUsers) {
      byKey.set(`${u.role}_${u.mobileNumber}`, {
        id: u.internalUserId,
        mobile: u.mobileNumber,
        role: u.role,
        name: u.displayName,
        email: u.email || '',
        designation: u.designation || '',
        department: u.department || '',
        branch: u.branch || '',
        allowedModules: u.allowedModules,
        appScope: u.appScope,
        active: u.active,
        updatedAt: u.updatedAtIso,
      });
    }
    for (const r of jsonRows) {
      const m = normalizeMobile10(r.mobile ?? r.phone);
      const roleStr = String(r.role || 'customer').toLowerCase();
      if (m) byKey.set(`${roleStr}_${m}`, r);
    }
    res.json({ ok: true, accounts: Array.from(byKey.values()) });
  });

  app.post('/api/local-directory/accounts', (req: Request, res: Response) => {
    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<
      string,
      unknown
    >;
    const mobile = normalizeMobile10(body.mobile ?? body.mobileNumber ?? body.phone);
    if (mobile.length !== 10) {
      res.status(400).json({ ok: false, error: 'Valid 10-digit mobile number is required.' });
      return;
    }
    const rawRole = String(body.role || 'customer').toLowerCase();
    const role: CentralRole =
      rawRole === 'admin' ? 'admin' : rawRole === 'employee' ? 'employee' : 'customer';
    const id = clampStr(body.id, 96) || `usr_${role}_${mobile}`;
    const updatedAt = new Date().toISOString();
    const entry = { ...body, id, mobile, role, updatedAt };
    const rows = readFlutterDirectory();
    const idx = rows.findIndex((r) => String(r.id) === id || normalizeMobile10(r.mobile) === mobile);
    if (idx >= 0) rows[idx] = entry;
    else rows.unshift(entry);
    writeFlutterDirectory(rows);

    const appScope: AppScope =
      body.appScope === 'planner' || body.appScope === 'planner-pro' ? body.appScope : 'both';
    authService.upsertUser({
      internalUserId: id,
      mobileNumber: mobile,
      role,
      appScope,
      displayName: clampStr(body.name ?? body.displayName, 120) || 'Solar User',
      email: clampStr(body.email, 120) || undefined,
      designation: clampStr(body.designation, 80) || undefined,
      department: clampStr(body.department, 80) || undefined,
      branch: clampStr(body.branch, 80) || undefined,
      allowedModules: Array.isArray(body.allowedModules)
        ? (body.allowedModules as EmployeeModuleKey[])
        : undefined,
      active: body.active === undefined ? true : Boolean(body.active),
      updatedAtIso: updatedAt,
    });
    void authService.flushCloudUserSyncQueue();

    res.json({ ok: true, account: entry, total: rows.length });
  });

  app.delete('/api/local-directory/accounts/:id', (req: Request, res: Response) => {
    const target = decodeURIComponent(String(req.params.id || '')).trim();
    const rows = readFlutterDirectory();
    const next = rows.filter(
      (r) => String(r.id) !== target && normalizeMobile10(r.mobile) !== normalizeMobile10(target)
    );
    writeFlutterDirectory(next);

    let deletedCentral = authService.deleteUser(target);
    if (!deletedCentral) {
      const m = normalizeMobile10(target);
      if (m) {
        for (const role of ['customer', 'employee', 'admin'] as CentralRole[]) {
          const rec = authService.getUserByMobileAndRole(m, role);
          if (rec && authService.deleteUser(rec.internalUserId)) {
            deletedCentral = true;
          }
        }
      }
    }
    if (deletedCentral) {
      void authService.flushCloudUserSyncQueue();
    }
    res.json({ ok: true, removed: rows.length - next.length, total: next.length });
  });

  return authService;
}
