import crypto from 'crypto';
import os from 'os';
import type { Express, Request, Response } from 'express';
import type {
  AssignedCustomerPlantSpec,
  DirectoryCustomerRecord,
  DirectoryEmployeeRecord,
  EmployeeModuleKey,
  ProvisionedCustomerProfile,
  UserRole,
} from '../types/auth.ts';
import { ALL_EMPLOYEE_MODULES } from '../types/auth.ts';
import {
  APP_RELEASE_VERSION,
  createDriveSnapshot,
  getActiveDataDir,
  getStorageDriveStatus,
  readJsonFromActiveDrive,
  selectApprovedStorageDrives,
  writeJsonAtomicWithMirror,
} from './storageDriveConfig.ts';
import { loadLocalOperationsStore } from './localSyncStore.ts';
import {
  getCentralAuthService,
  resolveCentralSessionFromRequest,
  type AppScope,
} from './centralAuthDb.ts';

function mirrorCustomerToCentralAuth(
  record: DirectoryCustomerRecord,
  appScope: AppScope = 'both'
): void {
  try {
    const central = getCentralAuthService();
    const existing = central.getUserByMobileAndRole(record.mobileNumber, 'customer');
    central.upsertUser({
      internalUserId: existing?.internalUserId || `usr_cust_${record.mobileNumber}`,
      mobileNumber: record.mobileNumber,
      role: 'customer',
      appScope: appScope || existing?.appScope || 'both',
      displayName: record.displayName,
      email: record.email,
      customerProfile: buildCustomerProfile(record),
      assignedPlant: record.assignedPlant,
      allowedModules: [],
      active: record.active,
      updatedAtIso: record.updatedAtIso,
    });
  } catch (err) {
    console.warn('[CentralAuth] Customer mirror warning:', err);
  }
}

function mirrorEmployeeToCentralAuth(
  record: DirectoryEmployeeRecord,
  appScope: AppScope = 'both'
): void {
  try {
    const central = getCentralAuthService();
    const existing = central.getUserByMobileAndRole(record.mobileNumber, 'employee');
    central.upsertUser({
      internalUserId: existing?.internalUserId || `usr_emp_${record.mobileNumber}`,
      mobileNumber: record.mobileNumber,
      role: 'employee',
      appScope: appScope || existing?.appScope || 'both',
      displayName: record.fullName,
      email: record.email,
      designation: record.designation,
      department: record.department,
      branch: record.branch,
      territory: record.territory,
      allowedModules: record.allowedModules,
      active: record.active,
      updatedAtIso: record.updatedAtIso,
    });
  } catch (err) {
    console.warn('[CentralAuth] Employee mirror warning:', err);
  }
}

function flushCentralSyncBackground(): void {
  try {
    void getCentralAuthService().flushCloudUserSyncQueue();
  } catch {
    // Non-fatal background sync retry happens automatically via timer
  }
}

const TICKET_HASH_SALT = 'solar_planner_ticket_v1_474531b1';
const STORE_FILE_NAME = 'local-solar-directory.json';

const VALID_MODULES = new Set<EmployeeModuleKey>(ALL_EMPLOYEE_MODULES);
const VALID_BRANDS = new Set(['soliscloud', 'polycab']);
const VALID_METER_MODES = new Set(['auto', 'generation_only', 'full_meter']);
const VALID_CONNECTIVITY = new Set(['wifi', 'esim', 'lan']);
const VALID_CONN_MODES = new Set(['local_wifi_ip', 'https_bridge', 'cloud_api']);
const VALID_AUTO_SYNC = new Set([0, 5, 15, 30, 60]);
const VALID_PHASE_TYPES = new Set(['Single Phase', 'Three Phase']);
const VALID_TARIFF_CATS = new Set([
  'Domestic / Residential',
  'Commercial',
  'Industrial',
  'Agricultural',
]);

export interface LocalAdminAuthRecord {
  saltHex: string;
  hashHex: string;
  createdAtIso: string;
}

export interface LocalLoginTicketRecord {
  id: string;
  ticketType: 'credential_hash_v1';
  role: UserRole;
  active: boolean;
  mobileNumber: string;
  displayName: string;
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
    reportingManager?: string;
    joiningDate?: string;
    shiftTiming?: string;
    certification?: string;
  };
  allowedModules?: EmployeeModuleKey[];
  updatedAtIso: string;
}

export interface PendingEmployeeNameUpdate {
  ticketHash: string;
  mobileNumber: string;
  fullName: string;
  updatedAtIso: string;
}

interface LocalDirectoryStoreData {
  version: 1;
  adminAuth: LocalAdminAuthRecord | null;
  customers: Record<string, DirectoryCustomerRecord>;
  employees: Record<string, DirectoryEmployeeRecord>;
  tickets: Record<string, LocalLoginTicketRecord>;
  pendingEmployeeNameUpdates: Record<string, PendingEmployeeNameUpdate>;
  updatedAtIso: string;
}

const DEFAULT_STORE: LocalDirectoryStoreData = {
  version: 1,
  adminAuth: null,
  customers: {},
  employees: {},
  tickets: {},
  pendingEmployeeNameUpdates: {},
  updatedAtIso: new Date().toISOString(),
};

// In-memory Admin Bearer session tokens (never written to disk)
const SESSION_TTL_MS = 12 * 60 * 60 * 1000;
const activeAdminSessions = new Map<string, { createdAtMs: number; expiresAtMs: number }>();

// Simple per-IP rate limiter for admin login and name update endpoints
const rateLimitBuckets = new Map<string, { count: number; resetAtMs: number }>();

function checkRateLimit(key: string, maxRequests: number, windowMs: number): boolean {
  const now = Date.now();
  const bucket = rateLimitBuckets.get(key);
  if (!bucket || now > bucket.resetAtMs) {
    rateLimitBuckets.set(key, { count: 1, resetAtMs: now + windowMs });
    return true;
  }
  if (bucket.count >= maxRequests) {
    return false;
  }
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

function normalizeMobile(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  const digits = raw.replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) {
    return digits.slice(2);
  }
  return digits.slice(-10);
}

function clampStr(val: unknown, maxLen: number): string {
  if (typeof val !== 'string') return '';
  return val.trim().slice(0, maxLen);
}

function clampNum(val: unknown, min: number, max: number, fallback: number): number {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}

function isHexHash64(val: unknown): val is string {
  return typeof val === 'string' && /^[a-f0-9]{64}$/.test(val);
}

export function computeServerLoginTicketHash(
  role: UserRole,
  mobile10: string,
  pin6: string
): string {
  const cleanMobile = normalizeMobile(mobile10);
  const cleanPin = (pin6 || '').replace(/\D/g, '').slice(0, 6);
  const raw = `${role}:${cleanMobile}:${cleanPin}:${TICKET_HASH_SALT}`;
  return crypto.createHash('sha256').update(raw, 'utf8').digest('hex');
}

function hashPasswordScrypt(password: string, saltHex?: string): { saltHex: string; hashHex: string } {
  const salt = saltHex || crypto.randomBytes(16).toString('hex');
  const derived = crypto.scryptSync(password, salt, 64).toString('hex');
  return { saltHex: salt, hashHex: derived };
}

function verifyPasswordScrypt(password: string, record: LocalAdminAuthRecord): boolean {
  try {
    const derived = crypto.scryptSync(password, record.saltHex, 64);
    const stored = Buffer.from(record.hashHex, 'hex');
    if (derived.length !== stored.length) return false;
    return crypto.timingSafeEqual(derived, stored);
  } catch {
    return false;
  }
}

function verifyEnvPasscode(candidate: string, envPasscode: string): boolean {
  const a = crypto.createHash('sha256').update(candidate, 'utf8').digest();
  const b = crypto.createHash('sha256').update(envPasscode, 'utf8').digest();
  return crypto.timingSafeEqual(a, b);
}

function getEnvAdminPasscode(): string {
  return (process.env.LOCAL_ADMIN_PASSCODE || '').trim();
}

function issueAdminBearerToken(): { token: string; expiresAtIso: string } {
  const now = Date.now();
  // Clean up expired tokens
  for (const [k, v] of activeAdminSessions.entries()) {
    if (v.expiresAtMs <= now) activeAdminSessions.delete(k);
  }
  const token = crypto.randomBytes(32).toString('hex');
  const expiresAtMs = now + SESSION_TTL_MS;
  activeAdminSessions.set(token, { createdAtMs: now, expiresAtMs });
  return { token, expiresAtIso: new Date(expiresAtMs).toISOString() };
}

export function verifyAdminBearerHeader(req: Request): string | null {
  const header = req.headers.authorization || '';
  if (!header.startsWith('Bearer ')) return null;
  const token = header.slice(7).trim();
  if (!token || token.length < 32) return null;
  const session = activeAdminSessions.get(token);
  if (session) {
    if (Date.now() > session.expiresAtMs) {
      activeAdminSessions.delete(token);
      return null;
    }
    return token;
  }
  const centralSession = resolveCentralSessionFromRequest(req);
  if (centralSession && centralSession.role === 'admin') {
    return token;
  }
  return null;
}

const STARTER_TICKET_HASHES = new Set<string>([
  computeServerLoginTicketHash('customer', '9052840543', '121026'),
  computeServerLoginTicketHash('employee', '9533334645', '012027'),
]);

export function isValidServerSyncActor(role: UserRole | null, ticketHash: string): boolean {
  if (!role || !isHexHash64(ticketHash)) return false;
  const store = loadStore();
  const ticket = store.tickets[ticketHash];
  if (ticket) {
    return ticket.role === role && ticket.active;
  }
  // Strictly allow only verified active tickets or built-in starter credentials (never arbitrary hashes)
  return STARTER_TICKET_HASHES.has(ticketHash);
}

export interface ResolvedServerRoleSession {
  role: UserRole;
  mobileNumber: string;
  displayName: string;
  ticketHash: string;
  customerRecord?: DirectoryCustomerRecord;
  employeeRecord?: DirectoryEmployeeRecord;
}

/**
 * Verifies an Employee or Customer session against the server directory & built-in starter credentials.
 * Used by role-scoped server routes (e.g. server-stored inverters & live sync) to enforce strict access control.
 */
export function resolveServerRoleActor(params: {
  role: unknown;
  ticketHash: unknown;
  mobileNumber?: unknown;
}): ResolvedServerRoleSession | null {
  const role: UserRole | null =
    params.role === 'employee' ? 'employee' : params.role === 'customer' ? 'customer' : null;
  if (!role || !isHexHash64(params.ticketHash)) return null;

  const store = loadStore();
  const ticket = store.tickets[params.ticketHash];
  if (ticket) {
    if (ticket.role !== role || !ticket.active) return null;
    return {
      role,
      mobileNumber: ticket.mobileNumber,
      displayName: ticket.displayName,
      ticketHash: params.ticketHash,
      customerRecord: role === 'customer' ? store.customers[ticket.mobileNumber] : undefined,
      employeeRecord: role === 'employee' ? store.employees[ticket.mobileNumber] : undefined,
    };
  }

  // Match built-in starter accounts if not overridden/deactivated in local store
  const starterCustomerHash = computeServerLoginTicketHash('customer', '9052840543', '121026');
  const starterEmployeeHash = computeServerLoginTicketHash('employee', '9533334645', '012027');
  if (role === 'customer' && params.ticketHash === starterCustomerHash) {
    const rec = store.customers['9052840543'];
    if (rec && !rec.active) return null;
    return {
      role: 'customer',
      mobileNumber: '9052840543',
      displayName: rec?.displayName || 'Solar Customer',
      ticketHash: params.ticketHash,
      customerRecord: rec,
    };
  }
  if (role === 'employee' && params.ticketHash === starterEmployeeHash) {
    const rec = store.employees['9533334645'];
    if (rec && !rec.active) return null;
    return {
      role: 'employee',
      mobileNumber: '9533334645',
      displayName: rec?.fullName || 'Solar Manager',
      ticketHash: params.ticketHash,
      employeeRecord: rec,
    };
  }

  // Match central OTP-authenticated users whose legacyTicketHash was minted by /api/auth/otp-exchange
  const cleanMob = normalizeMobile(params.mobileNumber);
  if (cleanMob.length === 10) {
    try {
      const centralUser = getCentralAuthService().getUserByMobileAndRole(cleanMob, role);
      if (centralUser && centralUser.active) {
        const expected = computeServerLoginTicketHash(role, cleanMob, cleanMob.slice(-6));
        if (params.ticketHash === expected) {
          return {
            role,
            mobileNumber: cleanMob,
            displayName: centralUser.displayName,
            ticketHash: params.ticketHash,
            customerRecord: role === 'customer' ? store.customers[cleanMob] : undefined,
            employeeRecord: role === 'employee' ? store.employees[cleanMob] : undefined,
          };
        }
      }
    } catch {
      // Non-fatal
    }
  }

  return null;
}

const directoryChangeListeners: Array<() => void> = [];

export function onLocalDirectoryChanged(listener: () => void): void {
  directoryChangeListeners.push(listener);
}

export function getLocalDirectoryRecordsSnapshot(): {
  customers: DirectoryCustomerRecord[];
  employees: DirectoryEmployeeRecord[];
  updatedAtIso: string;
} {
  const store = loadStore();
  return {
    customers: Object.values(store.customers).sort((a, b) =>
      (b.updatedAtIso || '').localeCompare(a.updatedAtIso || '')
    ),
    employees: Object.values(store.employees).sort((a, b) =>
      (b.updatedAtIso || '').localeCompare(a.updatedAtIso || '')
    ),
    updatedAtIso: store.updatedAtIso,
  };
}

export function applyCustomersFromExcelRows(
  rows: Array<Record<string, unknown>>
): { imported: number; skipped: number } {
  const store = loadStore();
  let imported = 0;
  let skipped = 0;
  const nowIso = new Date().toISOString();

  for (const row of rows.slice(0, 1000)) {
    const mobile = normalizeMobile(row.mobileNumber);
    if (mobile.length !== 10) {
      skipped += 1;
      continue;
    }
    const existing = store.customers[mobile];
    const newPin = clampStr(row.newPin, 6).replace(/\D/g, '');
    let ticketHash = existing?.ticketHash || '';
    let pinLast2 = existing?.pinLast2 || clampStr(row.pinLast2, 2) || '00';
    if (newPin.length === 6) {
      ticketHash = computeServerLoginTicketHash('customer', mobile, newPin);
      pinLast2 = newPin.slice(-2);
    } else if (!isHexHash64(ticketHash)) {
      // Default starter PIN when newly created from Excel without an explicit PIN: last 6 digits of mobile
      const fallbackPin = mobile.slice(-6);
      ticketHash = computeServerLoginTicketHash('customer', mobile, fallbackPin);
      pinLast2 = fallbackPin.slice(-2);
    }

    const activeRaw = String(row.active ?? 'true').trim().toLowerCase();
    const active = activeRaw !== 'false' && activeRaw !== '0' && activeRaw !== 'inactive' && activeRaw !== 'no';

    const assignedPlant = sanitizePlantSpec({
      ...(existing?.assignedPlant || {}),
      brand: row.plantBrand || existing?.assignedPlant?.brand || 'soliscloud',
      plantName: row.plantName || existing?.assignedPlant?.plantName || `${clampStr(row.displayName, 60) || 'Customer'} Solar Plant`,
      stationId: row.stationId !== undefined ? row.stationId : existing?.assignedPlant?.stationId,
      loggerSerial: row.loggerSerial !== undefined ? row.loggerSerial : existing?.assignedPlant?.loggerSerial,
      inverterSerial: row.inverterSerial !== undefined ? row.inverterSerial : existing?.assignedPlant?.inverterSerial,
      installedCapacityKwp: row.installedCapacityKwp ?? existing?.assignedPlant?.installedCapacityKwp ?? 5,
      exportTariffInr: row.exportTariffInr ?? existing?.assignedPlant?.exportTariffInr ?? 3.1,
    });

    const record: DirectoryCustomerRecord = {
      ...(existing || {}),
      mobileNumber: mobile,
      displayName: clampStr(row.displayName, 120) || existing?.displayName || 'Solar Customer',
      city: clampStr(row.city, 80) || existing?.city || 'Hyderabad',
      active,
      ticketHash,
      pinLast2,
      assignedPlant,
      updatedAtIso: nowIso,
    };

    const email = clampStr(row.email, 120);
    if (email) record.email = email;
    const state = clampStr(row.state, 60);
    if (state) record.state = state;
    const address = clampStr(row.address, 200);
    if (address) record.address = address;
    const discomName = clampStr(row.discomName, 80);
    if (discomName) record.discomName = discomName;
    const consumerNumber = clampStr(row.consumerNumber, 40);
    if (consumerNumber) record.consumerNumber = consumerNumber;
    const installationDate = clampStr(row.installationDate, 20);
    if (installationDate) record.installationDate = installationDate;
    const panelBrand = clampStr(row.panelBrand, 80);
    if (panelBrand) record.panelBrand = panelBrand;
    const inverterModel = clampStr(row.inverterModel, 80);
    if (inverterModel) record.inverterModel = inverterModel;
    const notes = clampStr(row.notes, 300);
    if (notes) record.notes = notes;
    if (typeof row.phaseType === 'string' && VALID_PHASE_TYPES.has(row.phaseType)) {
      record.phaseType = row.phaseType as DirectoryCustomerRecord['phaseType'];
    }
    if (typeof row.tariffCategory === 'string' && VALID_TARIFF_CATS.has(row.tariffCategory)) {
      record.tariffCategory = row.tariffCategory as DirectoryCustomerRecord['tariffCategory'];
    }

    if (existing?.ticketHash && existing.ticketHash !== ticketHash) {
      delete store.tickets[existing.ticketHash];
    }
    store.customers[mobile] = record;
    store.tickets[ticketHash] = buildCustomerTicket(record);
    mirrorCustomerToCentralAuth(record);
    imported += 1;
  }

  saveStore(store, true);
  flushCentralSyncBackground();
  return { imported, skipped };
}

export function applyEmployeesFromExcelRows(
  rows: Array<Record<string, unknown>>
): { imported: number; skipped: number } {
  const store = loadStore();
  let imported = 0;
  let skipped = 0;
  const nowIso = new Date().toISOString();

  for (const row of rows.slice(0, 1000)) {
    const mobile = normalizeMobile(row.mobileNumber);
    if (mobile.length !== 10) {
      skipped += 1;
      continue;
    }
    const existing = store.employees[mobile];
    const newPin = clampStr(row.newPin, 6).replace(/\D/g, '');
    let ticketHash = existing?.ticketHash || '';
    let pinLast2 = existing?.pinLast2 || clampStr(row.pinLast2, 2) || '00';
    if (newPin.length === 6) {
      ticketHash = computeServerLoginTicketHash('employee', mobile, newPin);
      pinLast2 = newPin.slice(-2);
    } else if (!isHexHash64(ticketHash)) {
      const fallbackPin = mobile.slice(-6);
      ticketHash = computeServerLoginTicketHash('employee', mobile, fallbackPin);
      pinLast2 = fallbackPin.slice(-2);
    }

    const activeRaw = String(row.active ?? 'true').trim().toLowerCase();
    const active = activeRaw !== 'false' && activeRaw !== '0' && activeRaw !== 'inactive' && activeRaw !== 'no';

    const rawMods = typeof row.allowedModules === 'string'
      ? row.allowedModules.split(/[|,;]/).map((s) => s.trim()).filter(Boolean)
      : row.allowedModules;

    const record: DirectoryEmployeeRecord = {
      ...(existing || {}),
      mobileNumber: mobile,
      employeeId: clampStr(row.employeeId, 40) || existing?.employeeId || `EMP-SOL-${mobile.slice(-4)}`,
      fullName: clampStr(row.fullName, 120) || existing?.fullName || 'Solar Employee',
      designation: clampStr(row.designation, 80) || existing?.designation || 'Solar Executive',
      department: clampStr(row.department, 80) || existing?.department || 'Solar EPC & Field Operations',
      branch: clampStr(row.branch, 80) || existing?.branch || 'Hyderabad Regional Hub',
      territory: clampStr(row.territory, 100) || existing?.territory || 'Telangana & Andhra Pradesh',
      allowedModules: sanitizeAllowedModules(rawMods && (!Array.isArray(rawMods) || rawMods.length > 0) ? rawMods : existing?.allowedModules),
      active,
      ticketHash,
      pinLast2,
      updatedAtIso: nowIso,
    };

    const email = clampStr(row.email, 120);
    if (email) record.email = email;
    const reportingManager = clampStr(row.reportingManager, 100);
    if (reportingManager) record.reportingManager = reportingManager;
    const joiningDate = clampStr(row.joiningDate, 20);
    if (joiningDate) record.joiningDate = joiningDate;
    const shiftTiming = clampStr(row.shiftTiming, 60);
    if (shiftTiming) record.shiftTiming = shiftTiming;
    const certification = clampStr(row.certification, 120);
    if (certification) record.certification = certification;
    const notes = clampStr(row.notes, 300);
    if (notes) record.notes = notes;

    if (existing?.ticketHash && existing.ticketHash !== ticketHash) {
      delete store.tickets[existing.ticketHash];
      delete store.pendingEmployeeNameUpdates[existing.ticketHash];
    }
    store.employees[mobile] = record;
    store.tickets[ticketHash] = buildEmployeeTicket(record);
    mirrorEmployeeToCentralAuth(record);
    imported += 1;
  }

  saveStore(store, true);
  flushCentralSyncBackground();
  return { imported, skipped };
}

export function applyEmployeeNameUpdateFromSync(params: {
  ticketHash: string;
  mobileNumber: string;
  fullName: string;
  updatedAtIso?: string;
}): boolean {
  const mobile = normalizeMobile(params.mobileNumber);
  const fullName = clampStr(params.fullName, 120);
  if (!isHexHash64(params.ticketHash) || mobile.length !== 10 || fullName.length < 2) {
    return false;
  }

  const store = loadStore();
  const nowIso = params.updatedAtIso || new Date().toISOString();
  const ticket = store.tickets[params.ticketHash];
  if (ticket) {
    if (ticket.role !== 'employee' || ticket.mobileNumber !== mobile || !ticket.active) {
      return false;
    }
    if (ticket.updatedAtIso && ticket.updatedAtIso > nowIso) {
      return true;
    }
    ticket.displayName = fullName;
    if (ticket.employeeProfile) {
      ticket.employeeProfile.fullName = fullName;
    }
    ticket.updatedAtIso = nowIso;

    const empRecord = store.employees[mobile];
    if (empRecord && empRecord.ticketHash === params.ticketHash) {
      empRecord.fullName = fullName;
      empRecord.nameUpdatedByEmployeeAt = nowIso;
      empRecord.updatedAtIso = nowIso;
    }
  }

  const existingPending = store.pendingEmployeeNameUpdates[params.ticketHash];
  if (!existingPending || existingPending.updatedAtIso <= nowIso) {
    store.pendingEmployeeNameUpdates[params.ticketHash] = {
      ticketHash: params.ticketHash,
      mobileNumber: mobile,
      fullName,
      updatedAtIso: nowIso,
    };
  }
  saveStore(store);
  return true;
}

function loadStore(): LocalDirectoryStoreData {
  try {
    const parsed = readJsonFromActiveDrive<Partial<LocalDirectoryStoreData>>(STORE_FILE_NAME);
    if (!parsed) {
      return {
        ...DEFAULT_STORE,
        customers: {},
        employees: {},
        tickets: {},
        pendingEmployeeNameUpdates: {},
        updatedAtIso: new Date().toISOString(),
      };
    }
    return {
      version: 1,
      adminAuth:
        parsed.adminAuth &&
        typeof parsed.adminAuth.saltHex === 'string' &&
        typeof parsed.adminAuth.hashHex === 'string'
          ? parsed.adminAuth
          : null,
      customers: parsed.customers && typeof parsed.customers === 'object' ? parsed.customers : {},
      employees: parsed.employees && typeof parsed.employees === 'object' ? parsed.employees : {},
      tickets: parsed.tickets && typeof parsed.tickets === 'object' ? parsed.tickets : {},
      pendingEmployeeNameUpdates:
        parsed.pendingEmployeeNameUpdates &&
        typeof parsed.pendingEmployeeNameUpdates === 'object'
          ? parsed.pendingEmployeeNameUpdates
          : {},
      updatedAtIso:
        typeof parsed.updatedAtIso === 'string' ? parsed.updatedAtIso : new Date().toISOString(),
    };
  } catch (err) {
    console.warn('[LocalDirectory] Failed to load store, starting clean:', err);
    return {
      ...DEFAULT_STORE,
      customers: {},
      employees: {},
      tickets: {},
      pendingEmployeeNameUpdates: {},
      updatedAtIso: new Date().toISOString(),
    };
  }
}

function saveStore(store: LocalDirectoryStoreData, skipListeners = false): void {
  store.updatedAtIso = new Date().toISOString();
  writeJsonAtomicWithMirror(STORE_FILE_NAME, store);
  if (!skipListeners) {
    for (const listener of directoryChangeListeners) {
      try {
        listener();
      } catch (err) {
        console.warn('[LocalDirectory] Excel sync listener warning:', err);
      }
    }
  }
}

function sanitizePlantSpec(raw: unknown): AssignedCustomerPlantSpec {
  const src = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
  const brand =
    typeof src.brand === 'string' && VALID_BRANDS.has(src.brand)
      ? (src.brand as AssignedCustomerPlantSpec['brand'])
      : 'soliscloud';
  const plantName = clampStr(src.plantName, 80) || 'My Solar Plant';
  const stationId = clampStr(src.stationId, 80) || undefined;
  const loggerSerial = clampStr(src.loggerSerial, 80) || undefined;
  const inverterSerial = clampStr(src.inverterSerial, 80) || undefined;
  const esimNumber = clampStr(src.esimNumber, 40) || undefined;
  const rawId = clampStr(src.id, 128);
  const slug = `${brand}_${loggerSerial || stationId || inverterSerial || plantName}`
    .toLowerCase()
    .replace(/[^a-z0-9_\-]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 96);
  const id = rawId && /^[a-zA-Z0-9_\-]+$/.test(rawId) ? rawId : slug || `plant_${Date.now()}`;

  const loggerConnectivity =
    typeof src.loggerConnectivity === 'string' && VALID_CONNECTIVITY.has(src.loggerConnectivity)
      ? (src.loggerConnectivity as AssignedCustomerPlantSpec['loggerConnectivity'])
      : 'wifi';
  const loggerConnectionMode =
    typeof src.loggerConnectionMode === 'string' && VALID_CONN_MODES.has(src.loggerConnectionMode)
      ? (src.loggerConnectionMode as AssignedCustomerPlantSpec['loggerConnectionMode'])
      : 'cloud_api';
  const rawUrl = clampStr(src.loggerEndpointUrl, 240);
  const loggerEndpointUrl = /^https?:\/\/[^\s@]+$/.test(rawUrl) ? rawUrl : undefined;

  const installedCapacityKwp = Number(clampNum(src.installedCapacityKwp, 0.1, 5000, 5).toFixed(2));
  const exportTariffInr = Number(clampNum(src.exportTariffInr, 0, 50, 3.1).toFixed(2));
  const meterMode =
    typeof src.meterMode === 'string' && VALID_METER_MODES.has(src.meterMode)
      ? (src.meterMode as AssignedCustomerPlantSpec['meterMode'])
      : 'auto';
  const rawAuto = Number(src.autoSyncMinutes);
  const autoSyncMinutes = (VALID_AUTO_SYNC.has(rawAuto) ? rawAuto : 15) as
    | 0
    | 5
    | 15
    | 30
    | 60;

  const clean: AssignedCustomerPlantSpec = {
    id,
    brand,
    plantName,
    installedCapacityKwp,
    exportTariffInr,
    meterMode,
    autoSyncMinutes,
    loggerConnectivity,
    loggerConnectionMode,
  };
  if (stationId) clean.stationId = stationId;
  if (loggerSerial) clean.loggerSerial = loggerSerial;
  if (inverterSerial) clean.inverterSerial = inverterSerial;
  if (esimNumber) clean.esimNumber = esimNumber;
  if (loggerEndpointUrl) clean.loggerEndpointUrl = loggerEndpointUrl;
  return clean;
}

function sanitizeAllowedModules(mods: unknown): EmployeeModuleKey[] {
  if (!Array.isArray(mods)) return [...ALL_EMPLOYEE_MODULES];
  const unique = new Set<EmployeeModuleKey>();
  for (const item of mods) {
    if (typeof item === 'string' && VALID_MODULES.has(item as EmployeeModuleKey)) {
      unique.add(item as EmployeeModuleKey);
    }
  }
  const result = Array.from(unique).slice(0, 10);
  return result.length > 0 ? result : ['dashboard'];
}

function buildCustomerProfile(rec: DirectoryCustomerRecord): ProvisionedCustomerProfile {
  const out: ProvisionedCustomerProfile = {
    customerName: rec.displayName,
    mobileNumber: rec.mobileNumber,
    city: rec.city,
    systemCapacityKwp: rec.assignedPlant.installedCapacityKwp,
  };
  if (rec.email) out.email = rec.email;
  if (rec.state) out.state = rec.state;
  if (rec.address) out.address = rec.address;
  if (rec.discomName) out.discomName = rec.discomName;
  if (rec.consumerNumber) out.consumerNumber = rec.consumerNumber;
  if (rec.installationDate) out.installationDate = rec.installationDate;
  if (rec.inverterModel) out.inverterModel = rec.inverterModel;
  if (rec.panelBrand) out.panelBrand = rec.panelBrand;
  if (typeof rec.warrantyYears === 'number') out.warrantyYears = rec.warrantyYears;
  if (rec.phaseType) out.phaseType = rec.phaseType;
  if (rec.tariffCategory) out.tariffCategory = rec.tariffCategory;
  return out;
}

function buildCustomerTicket(rec: DirectoryCustomerRecord): LocalLoginTicketRecord {
  return {
    id: rec.ticketHash,
    ticketType: 'credential_hash_v1',
    role: 'customer',
    active: rec.active,
    mobileNumber: rec.mobileNumber,
    displayName: rec.active ? rec.displayName : 'Deactivated Account',
    ...(rec.active
      ? {
          customerProfile: buildCustomerProfile(rec),
          assignedPlant: rec.assignedPlant,
        }
      : {}),
    updatedAtIso: rec.updatedAtIso || new Date().toISOString(),
  };
}

function buildEmployeeTicket(rec: DirectoryEmployeeRecord): LocalLoginTicketRecord {
  return {
    id: rec.ticketHash,
    ticketType: 'credential_hash_v1',
    role: 'employee',
    active: rec.active,
    mobileNumber: rec.mobileNumber,
    displayName: rec.active ? rec.fullName : 'Deactivated Account',
    ...(rec.active
      ? {
          employeeProfile: {
            employeeId: rec.employeeId,
            fullName: rec.fullName,
            mobileNumber: rec.mobileNumber,
            email: rec.email,
            designation: rec.designation,
            department: rec.department,
            branch: rec.branch,
            territory: rec.territory,
            reportingManager: rec.reportingManager,
            joiningDate: rec.joiningDate,
            shiftTiming: rec.shiftTiming,
            certification: rec.certification,
          },
          allowedModules: rec.allowedModules,
        }
      : { allowedModules: [] }),
    updatedAtIso: rec.updatedAtIso || new Date().toISOString(),
  };
}

export function detectServerLanUrls(port: number): string[] {
  const urls: string[] = [`http://localhost:${port}`];
  try {
    const nets = os.networkInterfaces();
    for (const ifaceList of Object.values(nets)) {
      if (!ifaceList) continue;
      for (const netInfo of ifaceList) {
        if (netInfo.family === 'IPv4' && !netInfo.internal) {
          urls.push(`http://${netInfo.address}:${port}`);
        }
      }
    }
  } catch {
    // Ignore interface lookup errors in sandboxed environments
  }
  return Array.from(new Set(urls)).slice(0, 5);
}

export function registerLocalDirectoryRoutes(app: Express, port: number): void {
  // 1. Public Status Check (Zero PII)
  app.get('/api/local-directory/status', (_req: Request, res: Response) => {
    const store = loadStore();
    const drive = getStorageDriveStatus();
    const envPasscodeActive = getEnvAdminPasscode().length > 0;
    const adminConfigured = envPasscodeActive || Boolean(store.adminAuth);
    res.json({
      ok: true,
      localModeAvailable: true,
      adminConfigured,
      envPasscodeActive,
      releaseVersion: APP_RELEASE_VERSION,
      localUrls: detectServerLanUrls(port),
      driveSummary: {
        label: drive.primaryLabel,
        writable: drive.primaryWritable,
        freeGb: drive.primaryFreeGb,
        totalGb: drive.primaryTotalGb,
        mirrorConfigured: Boolean(drive.mirrorPath),
      },
      counts: {
        customers: Object.keys(store.customers).length,
        employees: Object.keys(store.employees).length,
        pendingNameUpdates: Object.keys(store.pendingEmployeeNameUpdates).length,
      },
      updatedAtIso: store.updatedAtIso,
    });
  });

  // 2. One-Time First-Run Local Admin Password Setup (locks itself once claimed)
  app.post('/api/local-directory/admin/setup', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkRateLimit(`setup:${ip}`, 10, 15 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many setup attempts. Please wait a few minutes.' });
      return;
    }

    if (getEnvAdminPasscode().length > 0) {
      res.status(409).json({
        ok: false,
        error: 'Local Admin password is already configured via server environment variables.',
      });
      return;
    }

    const store = loadStore();
    if (store.adminAuth) {
      res.status(409).json({
        ok: false,
        error: 'Local Admin password has already been claimed. Please sign in with your password.',
      });
      return;
    }

    const password = typeof req.body?.password === 'string' ? req.body.password.trim() : '';
    if (password.length < 8 || password.length > 128) {
      res.status(400).json({
        ok: false,
        error: 'Choose a Local Admin password between 8 and 128 characters.',
      });
      return;
    }

    const { saltHex, hashHex } = hashPasswordScrypt(password);
    store.adminAuth = {
      saltHex,
      hashHex,
      createdAtIso: new Date().toISOString(),
    };
    saveStore(store);

    const session = issueAdminBearerToken();
    res.json({
      ok: true,
      token: session.token,
      expiresAtIso: session.expiresAtIso,
      message: 'Local Laptop Admin password saved securely.',
    });
  });

  // 3. Local Admin Login -> In-Memory Bearer Token
  app.post('/api/local-directory/admin/login', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkRateLimit(`login:${ip}`, 15, 10 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many login attempts. Please retry shortly.' });
      return;
    }

    const password = typeof req.body?.password === 'string' ? req.body.password.trim() : '';
    if (!password) {
      res.status(400).json({ ok: false, error: 'Enter your Local Admin password.' });
      return;
    }

    const envPasscode = getEnvAdminPasscode();
    const store = loadStore();

    let valid = false;
    if (envPasscode.length > 0) {
      valid = verifyEnvPasscode(password, envPasscode);
    } else if (store.adminAuth) {
      valid = verifyPasswordScrypt(password, store.adminAuth);
    } else {
      res.status(409).json({
        ok: false,
        needsSetup: true,
        error: 'Local Admin password has not been configured yet. Complete first-run setup.',
      });
      return;
    }

    if (!valid) {
      res.status(401).json({ ok: false, error: 'Incorrect Local Admin password.' });
      return;
    }

    const session = issueAdminBearerToken();
    res.json({
      ok: true,
      token: session.token,
      expiresAtIso: session.expiresAtIso,
    });
  });

  // 4. Local Admin Logout
  app.post('/api/local-directory/admin/logout', (req: Request, res: Response) => {
    const token = verifyAdminBearerHeader(req);
    if (token) {
      activeAdminSessions.delete(token);
    }
    res.json({ ok: true });
  });

  // 5. Admin-Only: Fetch Full Local Directory + Pending Employee Name Updates
  app.get('/api/local-directory/records', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const store = loadStore();
    const customers = Object.values(store.customers).sort((a, b) =>
      (b.updatedAtIso || '').localeCompare(a.updatedAtIso || '')
    );
    const employees = Object.values(store.employees).sort((a, b) =>
      (b.updatedAtIso || '').localeCompare(a.updatedAtIso || '')
    );
    const pendingNameUpdates = Object.values(store.pendingEmployeeNameUpdates).sort((a, b) =>
      b.updatedAtIso.localeCompare(a.updatedAtIso)
    );
    res.json({
      ok: true,
      customers,
      employees,
      pendingNameUpdates,
      updatedAtIso: store.updatedAtIso,
      storageFileName: `${getActiveDataDir()}/${STORE_FILE_NAME}`,
    });
  });

  // 6. Admin-Only: Save / Update Customer & Assigned Solar Plant
  app.post('/api/local-directory/customers', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const body = (req.body || {}) as Record<string, unknown>;
    const mobile = normalizeMobile(body.mobileNumber);
    if (mobile.length !== 10) {
      res.status(400).json({ ok: false, error: 'Enter a valid 10-digit Indian mobile number.' });
      return;
    }

    const store = loadStore();
    const existing = store.customers[mobile];
    const newPin = clampStr(body.newPin, 6).replace(/\D/g, '');
    const providedHash = isHexHash64(body.ticketHash) ? body.ticketHash : '';

    let ticketHash = '';
    let pinLast2 = existing?.pinLast2 || clampStr(body.pinLast2, 2) || '00';
    if (newPin.length === 6) {
      ticketHash = computeServerLoginTicketHash('customer', mobile, newPin);
      pinLast2 = newPin.slice(-2);
    } else if (providedHash) {
      ticketHash = providedHash;
    } else if (existing?.ticketHash && isHexHash64(existing.ticketHash)) {
      ticketHash = existing.ticketHash;
    } else {
      res.status(400).json({ ok: false, error: 'Assign a 6-digit login PIN for the new customer.' });
      return;
    }

    const assignedPlant = sanitizePlantSpec(body.assignedPlant);
    const nowIso = new Date().toISOString();

    const record: DirectoryCustomerRecord = {
      mobileNumber: mobile,
      displayName: clampStr(body.displayName, 120) || 'Solar Customer',
      city: clampStr(body.city, 80) || 'Hyderabad',
      active: Boolean(body.active),
      ticketHash,
      pinLast2,
      assignedPlant,
      updatedAtIso: nowIso,
    };

    const email = clampStr(body.email, 120);
    if (email) record.email = email;
    const state = clampStr(body.state, 60);
    if (state) record.state = state;
    const address = clampStr(body.address, 200);
    if (address) record.address = address;
    const discomName = clampStr(body.discomName, 80);
    if (discomName) record.discomName = discomName;
    const consumerNumber = clampStr(body.consumerNumber, 40);
    if (consumerNumber) record.consumerNumber = consumerNumber;
    const installationDate = clampStr(body.installationDate, 20);
    if (installationDate) record.installationDate = installationDate;
    const panelBrand = clampStr(body.panelBrand, 80);
    if (panelBrand) record.panelBrand = panelBrand;
    const inverterModel = clampStr(body.inverterModel, 80);
    if (inverterModel) record.inverterModel = inverterModel;
    const notes = clampStr(body.notes, 300);
    if (notes) record.notes = notes;
    if (typeof body.warrantyYears === 'number' && Number.isFinite(body.warrantyYears)) {
      record.warrantyYears = Math.round(clampNum(body.warrantyYears, 0, 40, 25));
    }
    if (typeof body.phaseType === 'string' && VALID_PHASE_TYPES.has(body.phaseType)) {
      record.phaseType = body.phaseType as DirectoryCustomerRecord['phaseType'];
    }
    if (typeof body.tariffCategory === 'string' && VALID_TARIFF_CATS.has(body.tariffCategory)) {
      record.tariffCategory = body.tariffCategory as DirectoryCustomerRecord['tariffCategory'];
    }

    if (existing?.ticketHash && existing.ticketHash !== ticketHash) {
      delete store.tickets[existing.ticketHash];
    }
    store.customers[mobile] = record;
    store.tickets[ticketHash] = buildCustomerTicket(record);
    saveStore(store);
    const appScope: AppScope =
      body.appScope === 'planner' || body.appScope === 'planner-pro' ? body.appScope : 'both';
    mirrorCustomerToCentralAuth(record, appScope);
    flushCentralSyncBackground();

    res.json({
      ok: true,
      customer: record,
      pinAssigned: newPin.length === 6 ? newPin : undefined,
    });
  });

  // 7. Admin-Only: Delete Customer
  app.delete('/api/local-directory/customers/:mobile', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const mobile = normalizeMobile(req.params.mobile);
    if (mobile.length !== 10) {
      res.status(400).json({ ok: false, error: 'Invalid mobile number.' });
      return;
    }
    const store = loadStore();
    const existing = store.customers[mobile];
    if (existing) {
      if (existing.ticketHash) delete store.tickets[existing.ticketHash];
      delete store.customers[mobile];
      saveStore(store);
    }
    try {
      const central = getCentralAuthService();
      const centralRec = central.getUserByMobileAndRole(mobile, 'customer');
      if (centralRec) {
        central.deleteUser(centralRec.internalUserId);
        flushCentralSyncBackground();
      }
    } catch {
      // Non-fatal
    }
    res.json({ ok: true });
  });

  // 8. Admin-Only: Save / Update Employee
  app.post('/api/local-directory/employees', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const body = (req.body || {}) as Record<string, unknown>;
    const mobile = normalizeMobile(body.mobileNumber);
    if (mobile.length !== 10) {
      res.status(400).json({ ok: false, error: 'Enter a valid 10-digit Indian mobile number.' });
      return;
    }

    const store = loadStore();
    const existing = store.employees[mobile];
    const newPin = clampStr(body.newPin, 6).replace(/\D/g, '');
    const providedHash = isHexHash64(body.ticketHash) ? body.ticketHash : '';

    let ticketHash = '';
    let pinLast2 = existing?.pinLast2 || clampStr(body.pinLast2, 2) || '00';
    if (newPin.length === 6) {
      ticketHash = computeServerLoginTicketHash('employee', mobile, newPin);
      pinLast2 = newPin.slice(-2);
    } else if (providedHash) {
      ticketHash = providedHash;
    } else if (existing?.ticketHash && isHexHash64(existing.ticketHash)) {
      ticketHash = existing.ticketHash;
    } else {
      res.status(400).json({ ok: false, error: 'Assign a 6-digit login PIN for the new employee.' });
      return;
    }

    const nowIso = new Date().toISOString();
    const record: DirectoryEmployeeRecord = {
      mobileNumber: mobile,
      employeeId: clampStr(body.employeeId, 40) || `EMP-SOL-${mobile.slice(-4)}`,
      fullName: clampStr(body.fullName, 120) || 'Solar Employee',
      designation: clampStr(body.designation, 80) || 'Solar Executive',
      department: clampStr(body.department, 80) || 'Solar EPC & Field Operations',
      branch: clampStr(body.branch, 80) || 'Hyderabad Regional Hub',
      territory: clampStr(body.territory, 100) || 'Telangana & Andhra Pradesh',
      allowedModules: sanitizeAllowedModules(body.allowedModules),
      active: Boolean(body.active),
      ticketHash,
      pinLast2,
      updatedAtIso: nowIso,
    };

    const email = clampStr(body.email, 120);
    if (email) record.email = email;
    const reportingManager = clampStr(body.reportingManager, 100);
    if (reportingManager) record.reportingManager = reportingManager;
    const joiningDate = clampStr(body.joiningDate, 20);
    if (joiningDate) record.joiningDate = joiningDate;
    const shiftTiming = clampStr(body.shiftTiming, 60);
    if (shiftTiming) record.shiftTiming = shiftTiming;
    const certification = clampStr(body.certification, 120);
    if (certification) record.certification = certification;
    const notes = clampStr(body.notes, 300);
    if (notes) record.notes = notes;
    const nameUpdatedByEmployeeAt = clampStr(body.nameUpdatedByEmployeeAt, 40);
    if (nameUpdatedByEmployeeAt) record.nameUpdatedByEmployeeAt = nameUpdatedByEmployeeAt;

    if (existing?.ticketHash && existing.ticketHash !== ticketHash) {
      delete store.tickets[existing.ticketHash];
      delete store.pendingEmployeeNameUpdates[existing.ticketHash];
    }
    delete store.pendingEmployeeNameUpdates[ticketHash];

    store.employees[mobile] = record;
    store.tickets[ticketHash] = buildEmployeeTicket(record);
    saveStore(store);
    const appScope: AppScope =
      body.appScope === 'planner' || body.appScope === 'planner-pro' ? body.appScope : 'both';
    mirrorEmployeeToCentralAuth(record, appScope);
    flushCentralSyncBackground();

    res.json({
      ok: true,
      employee: record,
      pinAssigned: newPin.length === 6 ? newPin : undefined,
    });
  });

  // 9. Admin-Only: Delete Employee
  app.delete('/api/local-directory/employees/:mobile', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const mobile = normalizeMobile(req.params.mobile);
    if (mobile.length !== 10) {
      res.status(400).json({ ok: false, error: 'Invalid mobile number.' });
      return;
    }
    const store = loadStore();
    const existing = store.employees[mobile];
    if (existing) {
      if (existing.ticketHash) {
        delete store.tickets[existing.ticketHash];
        delete store.pendingEmployeeNameUpdates[existing.ticketHash];
      }
      delete store.employees[mobile];
      saveStore(store);
    }
    try {
      const central = getCentralAuthService();
      const centralRec = central.getUserByMobileAndRole(mobile, 'employee');
      if (centralRec) {
        central.deleteUser(centralRec.internalUserId);
        flushCentralSyncBackground();
      }
    } catch {
      // Non-fatal
    }
    res.json({ ok: true });
  });

  // 10. Admin-Only: Bulk Import / Sync Backup Snapshot into Local Store
  app.post('/api/local-directory/import', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const body = (req.body || {}) as {
      customers?: unknown[];
      employees?: unknown[];
    };
    const inCustomers = Array.isArray(body.customers) ? body.customers.slice(0, 500) : [];
    const inEmployees = Array.isArray(body.employees) ? body.employees.slice(0, 500) : [];

    const store = loadStore();
    let importedCustomers = 0;
    let importedEmployees = 0;

    for (const raw of inCustomers) {
      if (!raw || typeof raw !== 'object') continue;
      const item = raw as Record<string, unknown>;
      const mobile = normalizeMobile(item.mobileNumber);
      if (mobile.length !== 10) continue;
      const ticketHash = isHexHash64(item.ticketHash) ? item.ticketHash : '';
      if (!ticketHash) continue;

      const record: DirectoryCustomerRecord = {
        mobileNumber: mobile,
        displayName: clampStr(item.displayName, 120) || 'Solar Customer',
        city: clampStr(item.city, 80) || 'Hyderabad',
        active: Boolean(item.active),
        ticketHash,
        pinLast2: clampStr(item.pinLast2, 2) || '00',
        assignedPlant: sanitizePlantSpec(item.assignedPlant),
        updatedAtIso: clampStr(item.updatedAtIso, 40) || new Date().toISOString(),
      };
      if (clampStr(item.email, 120)) record.email = clampStr(item.email, 120);
      if (clampStr(item.state, 60)) record.state = clampStr(item.state, 60);
      if (clampStr(item.address, 200)) record.address = clampStr(item.address, 200);
      if (clampStr(item.discomName, 80)) record.discomName = clampStr(item.discomName, 80);
      if (clampStr(item.consumerNumber, 40)) record.consumerNumber = clampStr(item.consumerNumber, 40);
      if (clampStr(item.installationDate, 20)) record.installationDate = clampStr(item.installationDate, 20);
      if (clampStr(item.panelBrand, 80)) record.panelBrand = clampStr(item.panelBrand, 80);
      if (clampStr(item.inverterModel, 80)) record.inverterModel = clampStr(item.inverterModel, 80);
      if (clampStr(item.notes, 300)) record.notes = clampStr(item.notes, 300);
      if (typeof item.warrantyYears === 'number' && Number.isFinite(item.warrantyYears)) {
        record.warrantyYears = Math.round(clampNum(item.warrantyYears, 0, 40, 25));
      }
      if (typeof item.phaseType === 'string' && VALID_PHASE_TYPES.has(item.phaseType)) {
        record.phaseType = item.phaseType as DirectoryCustomerRecord['phaseType'];
      }
      if (typeof item.tariffCategory === 'string' && VALID_TARIFF_CATS.has(item.tariffCategory)) {
        record.tariffCategory = item.tariffCategory as DirectoryCustomerRecord['tariffCategory'];
      }

      const prev = store.customers[mobile];
      if (prev?.ticketHash && prev.ticketHash !== ticketHash) {
        delete store.tickets[prev.ticketHash];
      }
      store.customers[mobile] = record;
      store.tickets[ticketHash] = buildCustomerTicket(record);
      mirrorCustomerToCentralAuth(record);
      importedCustomers += 1;
    }

    for (const raw of inEmployees) {
      if (!raw || typeof raw !== 'object') continue;
      const item = raw as Record<string, unknown>;
      const mobile = normalizeMobile(item.mobileNumber);
      if (mobile.length !== 10) continue;
      const ticketHash = isHexHash64(item.ticketHash) ? item.ticketHash : '';
      if (!ticketHash) continue;

      const record: DirectoryEmployeeRecord = {
        mobileNumber: mobile,
        employeeId: clampStr(item.employeeId, 40) || `EMP-SOL-${mobile.slice(-4)}`,
        fullName: clampStr(item.fullName, 120) || 'Solar Employee',
        designation: clampStr(item.designation, 80) || 'Solar Executive',
        department: clampStr(item.department, 80) || 'Solar EPC & Field Operations',
        branch: clampStr(item.branch, 80) || 'Hyderabad Regional Hub',
        territory: clampStr(item.territory, 100) || 'Telangana & Andhra Pradesh',
        allowedModules: sanitizeAllowedModules(item.allowedModules),
        active: Boolean(item.active),
        ticketHash,
        pinLast2: clampStr(item.pinLast2, 2) || '00',
        updatedAtIso: clampStr(item.updatedAtIso, 40) || new Date().toISOString(),
      };
      if (clampStr(item.email, 120)) record.email = clampStr(item.email, 120);
      if (clampStr(item.reportingManager, 100)) {
        record.reportingManager = clampStr(item.reportingManager, 100);
      }
      if (clampStr(item.joiningDate, 20)) record.joiningDate = clampStr(item.joiningDate, 20);
      if (clampStr(item.shiftTiming, 60)) record.shiftTiming = clampStr(item.shiftTiming, 60);
      if (clampStr(item.certification, 120)) record.certification = clampStr(item.certification, 120);
      if (clampStr(item.notes, 300)) record.notes = clampStr(item.notes, 300);
      if (clampStr(item.nameUpdatedByEmployeeAt, 40)) {
        record.nameUpdatedByEmployeeAt = clampStr(item.nameUpdatedByEmployeeAt, 40);
      }

      const prev = store.employees[mobile];
      if (prev?.ticketHash && prev.ticketHash !== ticketHash) {
        delete store.tickets[prev.ticketHash];
      }
      store.employees[mobile] = record;
      store.tickets[ticketHash] = buildEmployeeTicket(record);
      mirrorEmployeeToCentralAuth(record);
      importedEmployees += 1;
    }

    saveStore(store);
    flushCentralSyncBackground();
    res.json({ ok: true, importedCustomers, importedEmployees });
  });

  // 11. Admin-Only: Clear a Pending Employee Name Update after Cloud Reconciliation
  app.post('/api/local-directory/clear-name-update', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    const ticketHash = req.body?.ticketHash;
    if (!isHexHash64(ticketHash)) {
      res.status(400).json({ ok: false, error: 'Invalid ticketHash.' });
      return;
    }
    const store = loadStore();
    if (store.pendingEmployeeNameUpdates[ticketHash]) {
      delete store.pendingEmployeeNameUpdates[ticketHash];
      saveStore(store);
    }
    res.json({ ok: true });
  });

  // 12. Credential-Scoped: Verify Customer or Employee Login against Local Laptop Store
  app.post('/api/local-directory/verify-login', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkRateLimit(`verify:${ip}`, 40, 5 * 60 * 1000)) {
      res.status(429).json({ ok: false, status: 'error', message: 'Too many login attempts.' });
      return;
    }

    const role = req.body?.role === 'employee' ? 'employee' : req.body?.role === 'customer' ? 'customer' : null;
    const mobile = normalizeMobile(req.body?.mobileNumber);
    const pin = clampStr(req.body?.pin, 6).replace(/\D/g, '');
    if (!role || mobile.length !== 10 || pin.length !== 6) {
      res.json({ ok: true, status: 'not_found' });
      return;
    }

    const ticketHash = computeServerLoginTicketHash(role, mobile, pin);
    const store = loadStore();
    const ticket = store.tickets[ticketHash];

    if (!ticket || ticket.role !== role || ticket.mobileNumber !== mobile) {
      res.json({ ok: true, status: 'not_found' });
      return;
    }

    if (!ticket.active) {
      res.json({ ok: true, status: 'deactivated', role, mobileNumber: mobile });
      return;
    }

    res.json({ ok: true, status: 'valid', ticket });
  });

  // 13. Credential-Scoped: Live Ticket Status Check (Admin -> Employee Real-Time Sync in Local Mode)
  app.post('/api/local-directory/ticket-status', (req: Request, res: Response) => {
    const ticketHash = req.body?.ticketHash;
    const role = req.body?.role === 'employee' ? 'employee' : req.body?.role === 'customer' ? 'customer' : null;
    if (!isHexHash64(ticketHash) || !role) {
      res.status(400).json({ ok: false, error: 'Invalid ticket lookup.' });
      return;
    }

    const store = loadStore();
    const ticket = store.tickets[ticketHash];
    if (!ticket || ticket.role !== role) {
      // Also return any pending employee name update if this ticket lives in Cloud Firestore only
      const pending = store.pendingEmployeeNameUpdates[ticketHash];
      res.json({
        ok: true,
        found: false,
        pendingNameUpdate: pending || null,
      });
      return;
    }

    res.json({
      ok: true,
      found: true,
      ticket,
    });
  });

  // 14. Credential-Scoped: Employee Self-Edit Display Name -> Interlinks Live with Admin Directory
  app.patch('/api/local-directory/employee-name', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkRateLimit(`empname:${ip}`, 30, 10 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many name update requests. Please wait a moment.' });
      return;
    }

    const ticketHash = req.body?.ticketHash;
    const mobileNumber = normalizeMobile(req.body?.mobileNumber);
    const fullName = clampStr(req.body?.fullName, 120);

    if (!isHexHash64(ticketHash) || mobileNumber.length !== 10) {
      res.status(400).json({ ok: false, error: 'Valid employee session credentials are required.' });
      return;
    }
    if (fullName.length < 2) {
      res.status(400).json({ ok: false, error: 'Display name must be at least 2 characters.' });
      return;
    }

    const store = loadStore();
    const nowIso = new Date().toISOString();
    let updatedLocalRecord = false;

    const ticket = store.tickets[ticketHash];
    if (ticket) {
      if (ticket.role !== 'employee' || ticket.mobileNumber !== mobileNumber) {
        res.status(403).json({ ok: false, error: 'Session credential mismatch.' });
        return;
      }
      if (!ticket.active) {
        res.status(403).json({ ok: false, error: 'Account is deactivated.' });
        return;
      }

      ticket.displayName = fullName;
      if (ticket.employeeProfile) {
        ticket.employeeProfile.fullName = fullName;
      }
      ticket.updatedAtIso = nowIso;

      const empRecord = store.employees[mobileNumber];
      if (empRecord && empRecord.ticketHash === ticketHash) {
        empRecord.fullName = fullName;
        empRecord.nameUpdatedByEmployeeAt = nowIso;
        empRecord.updatedAtIso = nowIso;
      }
      updatedLocalRecord = true;
    }

    // Record in bounded pending queue (max 200 entries) so Cloud/Hybrid Admin Console reconciles live to Firestore
    const existingPendingKeys = Object.keys(store.pendingEmployeeNameUpdates);
    if (existingPendingKeys.length >= 200 && !store.pendingEmployeeNameUpdates[ticketHash]) {
      const oldestKey = existingPendingKeys.sort((a, b) =>
        store.pendingEmployeeNameUpdates[a].updatedAtIso.localeCompare(
          store.pendingEmployeeNameUpdates[b].updatedAtIso
        )
      )[0];
      if (oldestKey) delete store.pendingEmployeeNameUpdates[oldestKey];
    }

    store.pendingEmployeeNameUpdates[ticketHash] = {
      ticketHash,
      mobileNumber,
      fullName,
      updatedAtIso: nowIso,
    };

    saveStore(store);
    res.json({
      ok: true,
      fullName,
      updatedAtIso: nowIso,
      updatedLocalRecord,
    });
  });

  // 15. Cloud-Admin Helper: Allow Cloud Admin Console to pull pending Employee name updates
  // Note: Strictly rate-limited and requires knowing exact 64-char ticketHashes from Firestore directory_employees!
  app.post('/api/local-directory/match-employee-name-updates', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkRateLimit(`match_name:${ip}`, 30, 10 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many requests. Please retry shortly.' });
      return;
    }
    const hashes = Array.isArray(req.body?.ticketHashes) ? req.body.ticketHashes.slice(0, 200) : [];
    const validHashes = hashes.filter(isHexHash64);
    if (validHashes.length === 0) {
      res.json({ ok: true, updates: [] });
      return;
    }
    const store = loadStore();
    const updates: PendingEmployeeNameUpdate[] = [];
    for (const h of validHashes) {
      const pending = store.pendingEmployeeNameUpdates[h];
      if (pending) updates.push(pending);
    }
    res.json({ ok: true, updates });
  });

  app.post('/api/local-directory/ack-employee-name-update', (req: Request, res: Response) => {
    const ip = getClientIp(req);
    if (!checkRateLimit(`ack_name:${ip}`, 30, 10 * 60 * 1000)) {
      res.status(429).json({ ok: false, error: 'Too many requests. Please retry shortly.' });
      return;
    }
    const ticketHash = req.body?.ticketHash;
    const expectedUpdatedAtIso = clampStr(req.body?.updatedAtIso, 40);
    if (!isHexHash64(ticketHash)) {
      res.status(400).json({ ok: false, error: 'Invalid ticketHash.' });
      return;
    }
    const store = loadStore();
    const pending = store.pendingEmployeeNameUpdates[ticketHash];
    if (pending && (!expectedUpdatedAtIso || pending.updatedAtIso === expectedUpdatedAtIso)) {
      delete store.pendingEmployeeNameUpdates[ticketHash];
      saveStore(store);
    }
    res.json({ ok: true });
  });

  // 16. Admin-Only: Inspect Active & Approved Host Storage Drives (D:\, E:\, NAS, ./data)
  app.get('/api/local-storage/drives', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    res.json({ ok: true, status: getStorageDriveStatus() });
  });

  // 17. Admin-Only: Switch Primary / Mirror Backup Drive Strictly Among Approved Server Drives
  app.post('/api/local-storage/select-drive', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    try {
      const primaryDriveId =
        typeof req.body?.primaryDriveId === 'string' ? req.body.primaryDriveId.trim() : undefined;
      const mirrorDriveId =
        req.body?.mirrorDriveId === null
          ? null
          : typeof req.body?.mirrorDriveId === 'string'
          ? req.body.mirrorDriveId.trim()
          : undefined;
      const migrateExistingFiles = req.body?.migrateExistingFiles !== false;

      const updated = selectApprovedStorageDrives({
        primaryDriveId,
        mirrorDriveId,
        migrateExistingFiles,
      });
      res.json({ ok: true, status: updated });
    } catch (err) {
      res.status(400).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Could not switch storage drive.',
      });
    }
  });

  // 18. Admin-Only: Trigger Immediate Timestamped Snapshot on Active Primary + Mirror Drives
  app.post('/api/local-storage/snapshot', (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Local Admin authorization required.' });
      return;
    }
    try {
      const dirStore = loadStore();
      const opsStore = loadLocalOperationsStore();
      const snapshot = createDriveSnapshot({
        customers: Object.values(dirStore.customers),
        employees: Object.values(dirStore.employees),
        operations: opsStore.collections,
      });
      res.json({
        ok: true,
        snapshot,
        status: getStorageDriveStatus(),
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Could not create drive snapshot.',
      });
    }
  });
}
