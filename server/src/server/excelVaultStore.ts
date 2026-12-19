import crypto from 'crypto';
import fs from 'fs';
import os from 'os';
import type { Express, Request, Response } from 'express';
import ExcelJS from 'exceljs';
import type {
  DirectoryCustomerRecord,
  DirectoryEmployeeRecord,
} from '../types/auth.ts';
import type {
  DiscoveredCloudPlant,
  InverterAuthMode,
  InverterBrandId,
  InverterDailyLog,
  InverterExtendedTelemetry,
  InverterMeterMode,
  InverterPlantProfile,
} from '../types/inverter.ts';
import {
  applyCustomersFromExcelRows,
  applyEmployeesFromExcelRows,
  getLocalDirectoryRecordsSnapshot,
  onLocalDirectoryChanged,
  resolveServerRoleActor,
  verifyAdminBearerHeader,
} from './localDirectoryStore.ts';
import {
  getActiveDataDir,
  readBufferFromActiveDrive,
  readJsonFromActiveDrive,
  resolveConfinedFilePath,
  writeBufferAtomicWithMirror,
  writeJsonAtomicWithMirror,
} from './storageDriveConfig.ts';
import { runCloudPortalAdapter } from './cloudPortalSync.ts';
import { scanXlsxBufferForThreats } from './securityGuard.ts';
import { isManagerOrAboveDesignation } from '../utils/roleHierarchy.ts';

const VAULT_FILE_NAME = 'local-inverter-vault.json';
const EXCEL_FILES = {
  inverters: 'inverters.xlsx',
  customers: 'customers.xlsx',
  employees: 'employees.xlsx',
} as const;

export type ServerExcelKind = keyof typeof EXCEL_FILES;

const VALID_BRANDS = new Set<InverterBrandId>(['soliscloud', 'polycab']);

const VALID_METER_MODES = new Set<InverterMeterMode>(['auto', 'generation_only', 'full_meter']);
const VALID_AUTO_SYNC = new Set([0, 5, 15, 30, 60]);

export interface ServerInverterStoredRecord {
  id: string;
  plantName: string;
  brand: InverterBrandId;
  authMode: InverterAuthMode;
  portalUsername: string;
  /** AES-256-GCM encrypted portal password or API secret (strictly server-only, never sent to client). */
  encryptedSecret?: string;
  regionUrl?: string;
  stationId?: string;
  inverterSerial?: string;
  loggerSerial?: string;
  installedCapacityKwp: number;
  exportTariffInr: number;
  meterMode: InverterMeterMode;
  autoSyncMinutes: 0 | 5 | 15 | 30 | 60;
  active: boolean;

  // Linked Customer Account & Site Location Info
  customerMobile?: string;
  customerName?: string;
  customerEmail?: string;
  locationAddress?: string;
  city?: string;
  state?: string;
  latitude?: number;
  longitude?: number;
  discomName?: string;
  consumerNumber?: string;
  tariffCategory?: string;
  phaseType?: string;
  installationDate?: string;
  panelBrand?: string;
  inverterModel?: string;
  notes?: string;

  // Latest Live Telemetry Snapshot
  hasSyncedData: boolean;
  todayDateKey: string;
  todayGenKwh: number;
  livePowerKw: number;
  todayUsageKwh?: number;
  todayExportKwh?: number;
  todayImportKwh?: number;
  lifetimeKwh?: number;
  hasSmartMeter: boolean;
  lastSyncedAtIso: string;
  lastSyncedAtIst: string;
  statusNote?: string;
  extendedTelemetry?: InverterExtendedTelemetry;
  recentDailyLogs?: InverterDailyLog[];
  updatedAtIso: string;
}

/** Public / role-safe inverter view (NEVER contains encryptedSecret or plaintext passwords). */
export interface PublicServerInverterRecord {
  id: string;
  plantName: string;
  brand: InverterBrandId;
  authMode: InverterAuthMode;
  portalUsername: string;
  hasSavedPassword: boolean;
  regionUrl?: string;
  stationId?: string;
  inverterSerial?: string;
  loggerSerial?: string;
  installedCapacityKwp: number;
  exportTariffInr: number;
  meterMode: InverterMeterMode;
  autoSyncMinutes: 0 | 5 | 15 | 30 | 60;
  active: boolean;

  // Location & Account Information (enriched from linked Customer record when available)
  customerMobile?: string;
  customerName?: string;
  customerEmail?: string;
  locationAddress?: string;
  city?: string;
  state?: string;
  latitude?: number;
  longitude?: number;
  discomName?: string;
  consumerNumber?: string;
  tariffCategory?: string;
  phaseType?: string;
  installationDate?: string;
  panelBrand?: string;
  inverterModel?: string;
  notes?: string;

  // Live Telemetry
  hasSyncedData: boolean;
  todayDateKey: string;
  todayGenKwh: number;
  livePowerKw: number;
  todayUsageKwh?: number;
  todayExportKwh?: number;
  todayImportKwh?: number;
  lifetimeKwh?: number;
  hasSmartMeter: boolean;
  lastSyncedAtIso: string;
  lastSyncedAtIst: string;
  statusNote?: string;
  extendedTelemetry?: InverterExtendedTelemetry;
  recentDailyLogs?: InverterDailyLog[];
  updatedAtIso: string;
}

interface InverterVaultStoreData {
  version: 1;
  inverters: Record<string, ServerInverterStoredRecord>;
  updatedAtIso: string;
}

// ============================================================================
// ENCRYPTION HELPERS (AES-256-GCM, SERVER-ONLY)
// ============================================================================

let cachedVaultKey: Buffer | null = null;

function getVaultEncryptionKey(): Buffer {
  if (cachedVaultKey) return cachedVaultKey;
  const envSecret = (process.env.INVERTER_VAULT_SECRET || '').trim();
  const seed = envSecret || `solar-planner-local-vault:${os.hostname()}:${process.cwd()}`;
  cachedVaultKey = crypto.scryptSync(seed, 'solar_inverter_vault_gcm_v1', 32);
  return cachedVaultKey;
}

function encryptSecret(plain: string): string {
  const trimmed = plain.trim();
  if (!trimmed) return '';
  const key = getVaultEncryptionKey();
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const encrypted = Buffer.concat([cipher.update(trimmed, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `v1:${iv.toString('hex')}:${tag.toString('hex')}:${encrypted.toString('hex')}`;
}

function decryptSecret(encoded?: string): string {
  if (!encoded || !encoded.startsWith('v1:')) return '';
  const parts = encoded.split(':');
  if (parts.length !== 4) return '';
  try {
    const key = getVaultEncryptionKey();
    const iv = Buffer.from(parts[1], 'hex');
    const tag = Buffer.from(parts[2], 'hex');
    const data = Buffer.from(parts[3], 'hex');
    const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(data), decipher.final()]).toString('utf8');
  } catch {
    return '';
  }
}

// ============================================================================
// UTILITY HELPERS
// ============================================================================

function clampStr(val: unknown, maxLen: number): string {
  if (val === null || val === undefined) return '';
  return String(val).trim().slice(0, maxLen);
}

function normalizeMobile(raw: unknown): string {
  const digits = clampStr(raw, 24).replace(/\D/g, '');
  if (digits.length === 12 && digits.startsWith('91')) return digits.slice(2);
  return digits.slice(-10);
}

function clampNum(val: unknown, min: number, max: number, fallback: number): number {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}

function optCoord(val: unknown, min: number, max: number): number | undefined {
  if (val === null || val === undefined || String(val).trim() === '') return undefined;
  const n = Number(val);
  if (!Number.isFinite(n) || n < min || n > max) return undefined;
  return Number(n.toFixed(6));
}

function normalizeBrand(raw: unknown): InverterBrandId {
  const s = clampStr(raw, 40).toLowerCase().replace(/[\s-]+/g, '_');
  if (VALID_BRANDS.has(s as InverterBrandId)) return s as InverterBrandId;
  if (s.includes('polycab')) return 'polycab';
  return 'soliscloud';
}

function toSafeInverterId(brand: string, keyPart?: string, fallbackName?: string): string {
  const raw = `${brand}_${keyPart || fallbackName || Date.now()}`
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 96);
  return raw || `inv_${Date.now()}`;
}

function getTodayDateKeyIst(): string {
  const now = new Date();
  const istMs = now.getTime() + 5.5 * 60 * 60 * 1000;
  return new Date(istMs).toISOString().slice(0, 10);
}

function formatIstNow(): string {
  try {
    return new Intl.DateTimeFormat('en-IN', {
      timeZone: 'Asia/Kolkata',
      day: '2-digit',
      month: 'short',
      hour: '2-digit',
      minute: '2-digit',
      hour12: true,
    }).format(new Date());
  } catch {
    return new Date().toISOString().slice(11, 16) + ' UTC';
  }
}

function neutralizeExcelFormula(val: unknown): string | number {
  if (typeof val === 'number' && Number.isFinite(val)) return val;
  const s = val === null || val === undefined ? '' : String(val);
  if (/^[=+\-@\t\r]/.test(s)) return `'${s}`;
  return s;
}

function cellToString(val: ExcelJS.CellValue): string {
  if (val === null || val === undefined) return '';
  if (typeof val === 'string') return val.replace(/^'([=+\-@])/, '$1').trim();
  if (typeof val === 'number' || typeof val === 'boolean') return String(val).trim();
  if (val instanceof Date) return val.toISOString().slice(0, 10);
  if (typeof val === 'object') {
    const o = val as unknown as Record<string, unknown>;
    if (typeof o.text === 'string') return o.text.trim();
    if (typeof o.result === 'string' || typeof o.result === 'number') return String(o.result).trim();
    if (Array.isArray(o.richText)) {
      return (o.richText as Array<{ text?: string }>).map((r) => r.text || '').join('').trim();
    }
  }
  return String(val).trim();
}

// ============================================================================
// VAULT LOAD / SAVE
// ============================================================================

function loadVault(): InverterVaultStoreData {
  try {
    const parsed = readJsonFromActiveDrive<Partial<InverterVaultStoreData>>(VAULT_FILE_NAME);
    if (parsed && parsed.inverters && typeof parsed.inverters === 'object') {
      return {
        version: 1,
        inverters: parsed.inverters,
        updatedAtIso:
          typeof parsed.updatedAtIso === 'string' ? parsed.updatedAtIso : new Date().toISOString(),
      };
    }
  } catch (err) {
    console.warn('[ExcelVault] Failed to load inverter vault, starting clean:', err);
  }
  return {
    version: 1,
    inverters: {},
    updatedAtIso: new Date().toISOString(),
  };
}

function saveVault(vault: InverterVaultStoreData): void {
  vault.updatedAtIso = new Date().toISOString();
  writeJsonAtomicWithMirror(VAULT_FILE_NAME, vault);
}

// ============================================================================
// EXCEL WORKBOOK GENERATORS (3 SEPARATE .XLSX FILES ON SERVER STORAGE)
// ============================================================================

function styleHeaderRow(sheet: ExcelJS.Worksheet, bgHex: string): void {
  const headerRow = sheet.getRow(1);
  headerRow.font = { bold: true, color: { argb: 'FFFFFFFF' }, size: 11 };
  headerRow.fill = {
    type: 'pattern',
    pattern: 'solid',
    fgColor: { argb: bgHex },
  };
  headerRow.alignment = { vertical: 'middle', horizontal: 'left' };
  headerRow.height = 24;
  sheet.views = [{ state: 'frozen', ySplit: 1 }];
}

export async function generateInvertersWorkbookBuffer(
  inverters: ServerInverterStoredRecord[],
  customersByMobile: Map<string, DirectoryCustomerRecord>
): Promise<Buffer> {
  const wb = new ExcelJS.Workbook();
  wb.creator = 'Solar Planner Server';
  wb.created = new Date();
  const sheet = wb.addWorksheet('Inverters');

  sheet.columns = [
    { header: 'Inverter ID', key: 'id', width: 26 },
    { header: 'Plant Name', key: 'plantName', width: 26 },
    { header: 'Brand', key: 'brand', width: 14 },
    { header: 'Auth Mode (website/api)', key: 'authMode', width: 20 },
    { header: 'Portal Username / API Key', key: 'portalUsername', width: 28 },
    { header: 'Portal Password / API Secret (blank=keep)', key: 'portalPassword', width: 34 },
    { header: 'Region URL', key: 'regionUrl', width: 26 },
    { header: 'Station ID', key: 'stationId', width: 20 },
    { header: 'Inverter Serial', key: 'inverterSerial', width: 20 },
    { header: 'Logger Serial', key: 'loggerSerial', width: 20 },
    { header: 'Capacity (kWp)', key: 'installedCapacityKwp', width: 15 },
    { header: 'Export Tariff (INR)', key: 'exportTariffInr', width: 17 },
    { header: 'Customer Mobile', key: 'customerMobile', width: 16 },
    { header: 'Customer Name', key: 'customerName', width: 24 },
    { header: 'Customer Email', key: 'customerEmail', width: 24 },
    { header: 'Location / Address', key: 'locationAddress', width: 32 },
    { header: 'City', key: 'city', width: 16 },
    { header: 'State', key: 'state', width: 16 },
    { header: 'Latitude', key: 'latitude', width: 13 },
    { header: 'Longitude', key: 'longitude', width: 13 },
    { header: 'DISCOM', key: 'discomName', width: 14 },
    { header: 'USC / Consumer No', key: 'consumerNumber', width: 18 },
    { header: 'Tariff Category', key: 'tariffCategory', width: 20 },
    { header: 'Phase Type', key: 'phaseType', width: 14 },
    { header: 'Installation Date', key: 'installationDate', width: 16 },
    { header: 'Panel Brand', key: 'panelBrand', width: 18 },
    { header: 'Inverter Model', key: 'inverterModel', width: 20 },
    { header: 'Active (Yes/No)', key: 'active', width: 14 },
    { header: 'Live Power (kW)', key: 'livePowerKw', width: 15 },
    { header: 'Today Gen (kWh)', key: 'todayGenKwh', width: 16 },
    { header: 'Lifetime (kWh)', key: 'lifetimeKwh', width: 16 },
    { header: 'Last Synced IST', key: 'lastSyncedAtIst', width: 20 },
    { header: 'Notes', key: 'notes', width: 26 },
  ];
  styleHeaderRow(sheet, 'FF0284C7');

  for (const inv of inverters) {
    const linked = inv.customerMobile ? customersByMobile.get(inv.customerMobile) : undefined;
    sheet.addRow({
      id: neutralizeExcelFormula(inv.id),
      plantName: neutralizeExcelFormula(inv.plantName),
      brand: neutralizeExcelFormula(inv.brand),
      authMode: neutralizeExcelFormula(inv.authMode),
      portalUsername: neutralizeExcelFormula(inv.portalUsername),
      portalPassword: inv.encryptedSecret ? '[SAVED_ON_SERVER]' : '',
      regionUrl: neutralizeExcelFormula(inv.regionUrl || ''),
      stationId: neutralizeExcelFormula(inv.stationId || ''),
      inverterSerial: neutralizeExcelFormula(inv.inverterSerial || ''),
      loggerSerial: neutralizeExcelFormula(inv.loggerSerial || ''),
      installedCapacityKwp: inv.installedCapacityKwp,
      exportTariffInr: inv.exportTariffInr,
      customerMobile: neutralizeExcelFormula(inv.customerMobile || ''),
      customerName: neutralizeExcelFormula(inv.customerName || linked?.displayName || ''),
      customerEmail: neutralizeExcelFormula(inv.customerEmail || linked?.email || ''),
      locationAddress: neutralizeExcelFormula(inv.locationAddress || linked?.address || ''),
      city: neutralizeExcelFormula(inv.city || linked?.city || ''),
      state: neutralizeExcelFormula(inv.state || linked?.state || ''),
      latitude: inv.latitude ?? '',
      longitude: inv.longitude ?? '',
      discomName: neutralizeExcelFormula(inv.discomName || linked?.discomName || ''),
      consumerNumber: neutralizeExcelFormula(inv.consumerNumber || linked?.consumerNumber || ''),
      tariffCategory: neutralizeExcelFormula(inv.tariffCategory || linked?.tariffCategory || ''),
      phaseType: neutralizeExcelFormula(inv.phaseType || linked?.phaseType || ''),
      installationDate: neutralizeExcelFormula(inv.installationDate || linked?.installationDate || ''),
      panelBrand: neutralizeExcelFormula(inv.panelBrand || linked?.panelBrand || ''),
      inverterModel: neutralizeExcelFormula(
        inv.inverterModel || inv.extendedTelemetry?.inverterModel || linked?.inverterModel || ''
      ),
      active: inv.active ? 'Yes' : 'No',
      livePowerKw: Number(inv.livePowerKw || 0),
      todayGenKwh: Number(inv.todayGenKwh || 0),
      lifetimeKwh: inv.lifetimeKwh !== undefined ? Number(inv.lifetimeKwh) : '',
      lastSyncedAtIst: neutralizeExcelFormula(inv.lastSyncedAtIst || ''),
      notes: neutralizeExcelFormula(inv.notes || ''),
    });
  }

  const out = await wb.xlsx.writeBuffer();
  return Buffer.from(out);
}

export async function generateCustomersWorkbookBuffer(
  customers: DirectoryCustomerRecord[]
): Promise<Buffer> {
  const wb = new ExcelJS.Workbook();
  wb.creator = 'Solar Planner Server';
  wb.created = new Date();
  const sheet = wb.addWorksheet('Customers');

  sheet.columns = [
    { header: 'Mobile Number', key: 'mobileNumber', width: 16 },
    { header: 'Customer Name', key: 'displayName', width: 24 },
    { header: 'Active (Yes/No)', key: 'active', width: 14 },
    { header: 'PIN Last 2', key: 'pinLast2', width: 12 },
    { header: 'New 6-Digit PIN (blank=keep)', key: 'newPin', width: 24 },
    { header: 'Email', key: 'email', width: 24 },
    { header: 'Address', key: 'address', width: 30 },
    { header: 'City', key: 'city', width: 16 },
    { header: 'State', key: 'state', width: 16 },
    { header: 'DISCOM', key: 'discomName', width: 14 },
    { header: 'USC / Consumer No', key: 'consumerNumber', width: 18 },
    { header: 'Assigned Plant Name', key: 'plantName', width: 24 },
    { header: 'Inverter Brand', key: 'plantBrand', width: 14 },
    { header: 'Capacity (kWp)', key: 'installedCapacityKwp', width: 15 },
    { header: 'Station ID', key: 'stationId', width: 18 },
    { header: 'Inverter Serial', key: 'inverterSerial', width: 18 },
    { header: 'Logger Serial', key: 'loggerSerial', width: 18 },
    { header: 'Export Tariff (INR)', key: 'exportTariffInr', width: 17 },
    { header: 'Phase Type', key: 'phaseType', width: 14 },
    { header: 'Tariff Category', key: 'tariffCategory', width: 20 },
    { header: 'Installation Date', key: 'installationDate', width: 16 },
    { header: 'Panel Brand', key: 'panelBrand', width: 18 },
    { header: 'Inverter Model', key: 'inverterModel', width: 18 },
    { header: 'Notes', key: 'notes', width: 26 },
    { header: 'Updated At', key: 'updatedAtIso', width: 22 },
  ];
  styleHeaderRow(sheet, 'FF059669');

  for (const c of customers) {
    sheet.addRow({
      mobileNumber: neutralizeExcelFormula(c.mobileNumber),
      displayName: neutralizeExcelFormula(c.displayName),
      active: c.active ? 'Yes' : 'No',
      pinLast2: neutralizeExcelFormula(c.pinLast2 || ''),
      newPin: '',
      email: neutralizeExcelFormula(c.email || ''),
      address: neutralizeExcelFormula(c.address || ''),
      city: neutralizeExcelFormula(c.city || ''),
      state: neutralizeExcelFormula(c.state || ''),
      discomName: neutralizeExcelFormula(c.discomName || ''),
      consumerNumber: neutralizeExcelFormula(c.consumerNumber || ''),
      plantName: neutralizeExcelFormula(c.assignedPlant?.plantName || ''),
      plantBrand: neutralizeExcelFormula(c.assignedPlant?.brand || 'soliscloud'),
      installedCapacityKwp: c.assignedPlant?.installedCapacityKwp ?? 5,
      stationId: neutralizeExcelFormula(c.assignedPlant?.stationId || ''),
      inverterSerial: neutralizeExcelFormula(c.assignedPlant?.inverterSerial || ''),
      loggerSerial: neutralizeExcelFormula(c.assignedPlant?.loggerSerial || ''),
      exportTariffInr: c.assignedPlant?.exportTariffInr ?? 3.1,
      phaseType: neutralizeExcelFormula(c.phaseType || ''),
      tariffCategory: neutralizeExcelFormula(c.tariffCategory || ''),
      installationDate: neutralizeExcelFormula(c.installationDate || ''),
      panelBrand: neutralizeExcelFormula(c.panelBrand || ''),
      inverterModel: neutralizeExcelFormula(c.inverterModel || ''),
      notes: neutralizeExcelFormula(c.notes || ''),
      updatedAtIso: neutralizeExcelFormula(c.updatedAtIso || ''),
    });
  }

  const out = await wb.xlsx.writeBuffer();
  return Buffer.from(out);
}

export async function generateEmployeesWorkbookBuffer(
  employees: DirectoryEmployeeRecord[]
): Promise<Buffer> {
  const wb = new ExcelJS.Workbook();
  wb.creator = 'Solar Planner Server';
  wb.created = new Date();
  const sheet = wb.addWorksheet('Employees');

  sheet.columns = [
    { header: 'Mobile Number', key: 'mobileNumber', width: 16 },
    { header: 'Employee ID', key: 'employeeId', width: 16 },
    { header: 'Full Name', key: 'fullName', width: 24 },
    { header: 'Active (Yes/No)', key: 'active', width: 14 },
    { header: 'PIN Last 2', key: 'pinLast2', width: 12 },
    { header: 'New 6-Digit PIN (blank=keep)', key: 'newPin', width: 24 },
    { header: 'Email', key: 'email', width: 24 },
    { header: 'Designation', key: 'designation', width: 22 },
    { header: 'Department', key: 'department', width: 24 },
    { header: 'Branch', key: 'branch', width: 22 },
    { header: 'Territory', key: 'territory', width: 24 },
    { header: 'Reporting Manager', key: 'reportingManager', width: 22 },
    { header: 'Joining Date', key: 'joiningDate', width: 14 },
    { header: 'Shift Timing', key: 'shiftTiming', width: 20 },
    { header: 'Certification', key: 'certification', width: 24 },
    { header: 'Allowed Modules (| separated)', key: 'allowedModules', width: 42 },
    { header: 'Notes', key: 'notes', width: 26 },
    { header: 'Updated At', key: 'updatedAtIso', width: 22 },
  ];
  styleHeaderRow(sheet, 'FFD97706');

  for (const e of employees) {
    sheet.addRow({
      mobileNumber: neutralizeExcelFormula(e.mobileNumber),
      employeeId: neutralizeExcelFormula(e.employeeId),
      fullName: neutralizeExcelFormula(e.fullName),
      active: e.active ? 'Yes' : 'No',
      pinLast2: neutralizeExcelFormula(e.pinLast2 || ''),
      newPin: '',
      email: neutralizeExcelFormula(e.email || ''),
      designation: neutralizeExcelFormula(e.designation),
      department: neutralizeExcelFormula(e.department),
      branch: neutralizeExcelFormula(e.branch),
      territory: neutralizeExcelFormula(e.territory),
      reportingManager: neutralizeExcelFormula(e.reportingManager || ''),
      joiningDate: neutralizeExcelFormula(e.joiningDate || ''),
      shiftTiming: neutralizeExcelFormula(e.shiftTiming || ''),
      certification: neutralizeExcelFormula(e.certification || ''),
      allowedModules: neutralizeExcelFormula((e.allowedModules || []).join(' | ')),
      notes: neutralizeExcelFormula(e.notes || ''),
      updatedAtIso: neutralizeExcelFormula(e.updatedAtIso || ''),
    });
  }

  const out = await wb.xlsx.writeBuffer();
  return Buffer.from(out);
}

export async function writeAllExcelFilesToDisk(): Promise<void> {
  const dirSnap = getLocalDirectoryRecordsSnapshot();
  const customersByMobile = new Map(dirSnap.customers.map((c) => [c.mobileNumber, c]));
  const vault = loadVault();
  const inverters = Object.values(vault.inverters).sort((a, b) =>
    a.plantName.localeCompare(b.plantName)
  );

  const [invBuf, custBuf, empBuf] = await Promise.all([
    generateInvertersWorkbookBuffer(inverters, customersByMobile),
    generateCustomersWorkbookBuffer(dirSnap.customers),
    generateEmployeesWorkbookBuffer(dirSnap.employees),
  ]);

  writeBufferAtomicWithMirror(EXCEL_FILES.inverters, invBuf);
  writeBufferAtomicWithMirror(EXCEL_FILES.customers, custBuf);
  writeBufferAtomicWithMirror(EXCEL_FILES.employees, empBuf);
}

// ============================================================================
// EXCEL WORKBOOK PARSERS (UPLOAD OR RELOAD FROM SERVER DISK)
// ============================================================================

async function readWorkbookRows(buffer: Buffer): Promise<Array<Record<string, string>>> {
  const wb = new ExcelJS.Workbook();
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  await wb.xlsx.load(buffer as any);
  const sheet = wb.worksheets[0];
  if (!sheet) return [];

  const headerMap = new Map<number, string>();
  const headerRow = sheet.getRow(1);
  headerRow.eachCell((cell, colNum) => {
    const label = cellToString(cell.value).toLowerCase().replace(/[^a-z0-9]+/g, '');
    if (label) headerMap.set(colNum, label);
  });

  const rows: Array<Record<string, string>> = [];
  sheet.eachRow((row, rowNum) => {
    if (rowNum === 1) return;
    const obj: Record<string, string> = {};
    let nonEmpty = false;
    row.eachCell((cell, colNum) => {
      const key = headerMap.get(colNum);
      if (!key) return;
      const val = cellToString(cell.value);
      if (val !== '') nonEmpty = true;
      obj[key] = val;
    });
    if (nonEmpty) rows.push(obj);
  });

  return rows;
}

function pickCell(row: Record<string, string>, candidates: string[]): string {
  for (const c of candidates) {
    const key = c.toLowerCase().replace(/[^a-z0-9]+/g, '');
    if (row[key] !== undefined && row[key] !== '') return row[key];
  }
  return '';
}

function applyInvertersFromParsedRows(
  rows: Array<Record<string, string>>
): { imported: number; skipped: number } {
  const vault = loadVault();
  const nowIso = new Date().toISOString();
  let imported = 0;
  let skipped = 0;

  for (const row of rows.slice(0, 1000)) {
    const plantName = pickCell(row, ['Plant Name', 'plantName', 'name']);
    const stationId = pickCell(row, ['Station ID', 'stationId']);
    const inverterSerial = pickCell(row, ['Inverter Serial', 'inverterSerial', 'serial']);
    const loggerSerial = pickCell(row, ['Logger Serial', 'loggerSerial']);
    const rawId = pickCell(row, ['Inverter ID', 'id']);
    if (!plantName && !stationId && !inverterSerial && !loggerSerial && !rawId) {
      skipped += 1;
      continue;
    }

    const brand = normalizeBrand(pickCell(row, ['Brand', 'inverterBrand', 'brand']) || 'soliscloud');
    const id = rawId
      ? rawId.replace(/[^a-zA-Z0-9_-]+/g, '_').slice(0, 96)
      : toSafeInverterId(brand, stationId || inverterSerial || loggerSerial, plantName);

    const existing = vault.inverters[id];
    const authModeRaw = pickCell(row, ['Auth Mode (website/api)', 'authMode', 'auth']).toLowerCase();
    const authMode: InverterAuthMode = authModeRaw === 'api' ? 'api' : existing?.authMode || 'website';

    const portalUsername =
      pickCell(row, ['Portal Username / API Key', 'portalUsername', 'username', 'apiKey']) ||
      existing?.portalUsername ||
      '';
    const rawPass = pickCell(row, [
      'Portal Password / API Secret (blank=keep)',
      'portalPassword',
      'password',
      'apiSecret',
    ]);
    const isPlaceholderPass =
      !rawPass ||
      rawPass === '[SAVED_ON_SERVER]' ||
      rawPass === '[KEEP_EXISTING]' ||
      /^\*+$/.test(rawPass);
    const encryptedSecret = !isPlaceholderPass
      ? encryptSecret(rawPass)
      : existing?.encryptedSecret;

    const activeRaw = pickCell(row, ['Active (Yes/No)', 'active', 'status']).toLowerCase();
    const active =
      activeRaw === ''
        ? existing?.active ?? true
        : activeRaw !== 'no' && activeRaw !== 'false' && activeRaw !== '0' && activeRaw !== 'inactive';

    const capRaw = pickCell(row, ['Capacity (kWp)', 'installedCapacityKwp', 'capacity']);
    const tariffRaw = pickCell(row, ['Export Tariff (INR)', 'exportTariffInr', 'tariff']);
    const liveRaw = pickCell(row, ['Live Power (kW)', 'livePowerKw']);
    const todayRaw = pickCell(row, ['Today Gen (kWh)', 'todayGenKwh']);
    const lifeRaw = pickCell(row, ['Lifetime (kWh)', 'lifetimeKwh']);

    const customerMobile = normalizeMobile(
      pickCell(row, ['Customer Mobile', 'customerMobile', 'mobile']) || existing?.customerMobile || ''
    );

    const rec: ServerInverterStoredRecord = {
      ...(existing || {}),
      id,
      plantName: plantName || existing?.plantName || `${brand.toUpperCase()} Plant`,
      brand,
      authMode,
      portalUsername,
      encryptedSecret,
      regionUrl: pickCell(row, ['Region URL', 'regionUrl', 'region']) || existing?.regionUrl,
      stationId: stationId || existing?.stationId,
      inverterSerial: inverterSerial || existing?.inverterSerial,
      loggerSerial: loggerSerial || existing?.loggerSerial,
      installedCapacityKwp: Number(
        clampNum(capRaw || existing?.installedCapacityKwp || 5, 0.1, 50000, 5).toFixed(2)
      ),
      exportTariffInr: Number(
        clampNum(tariffRaw || existing?.exportTariffInr || 3.1, 0, 50, 3.1).toFixed(2)
      ),
      meterMode: existing?.meterMode || 'auto',
      autoSyncMinutes: existing?.autoSyncMinutes ?? 15,
      active,
      customerMobile: customerMobile.length === 10 ? customerMobile : existing?.customerMobile,
      customerName:
        pickCell(row, ['Customer Name', 'customerName']) || existing?.customerName,
      customerEmail:
        pickCell(row, ['Customer Email', 'customerEmail', 'email']) || existing?.customerEmail,
      locationAddress:
        pickCell(row, ['Location / Address', 'locationAddress', 'address', 'location']) ||
        existing?.locationAddress,
      city: pickCell(row, ['City', 'city']) || existing?.city,
      state: pickCell(row, ['State', 'state']) || existing?.state,
      latitude: optCoord(pickCell(row, ['Latitude', 'latitude', 'lat']), -90, 90) ?? existing?.latitude,
      longitude:
        optCoord(pickCell(row, ['Longitude', 'longitude', 'lng', 'lon']), -180, 180) ??
        existing?.longitude,
      discomName: pickCell(row, ['DISCOM', 'discomName', 'discom']) || existing?.discomName,
      consumerNumber:
        pickCell(row, ['USC / Consumer No', 'consumerNumber', 'usc']) || existing?.consumerNumber,
      tariffCategory:
        pickCell(row, ['Tariff Category', 'tariffCategory']) || existing?.tariffCategory,
      phaseType: pickCell(row, ['Phase Type', 'phaseType']) || existing?.phaseType,
      installationDate:
        pickCell(row, ['Installation Date', 'installationDate']) || existing?.installationDate,
      panelBrand: pickCell(row, ['Panel Brand', 'panelBrand']) || existing?.panelBrand,
      inverterModel: pickCell(row, ['Inverter Model', 'inverterModel']) || existing?.inverterModel,
      notes: pickCell(row, ['Notes', 'notes']) || existing?.notes,
      hasSyncedData: existing?.hasSyncedData ?? Boolean(liveRaw || todayRaw),
      todayDateKey: existing?.todayDateKey || getTodayDateKeyIst(),
      livePowerKw: liveRaw ? clampNum(liveRaw, 0, 100000, existing?.livePowerKw || 0) : existing?.livePowerKw || 0,
      todayGenKwh: todayRaw ? clampNum(todayRaw, 0, 1000000, existing?.todayGenKwh || 0) : existing?.todayGenKwh || 0,
      lifetimeKwh: lifeRaw
        ? clampNum(lifeRaw, 0, 100000000, existing?.lifetimeKwh || 0)
        : existing?.lifetimeKwh,
      hasSmartMeter: existing?.hasSmartMeter ?? false,
      lastSyncedAtIso: existing?.lastSyncedAtIso || nowIso,
      lastSyncedAtIst: pickCell(row, ['Last Synced IST', 'lastSyncedAtIst']) || existing?.lastSyncedAtIst || 'Not synced yet',
      statusNote: existing?.statusNote,
      extendedTelemetry: existing?.extendedTelemetry,
      recentDailyLogs: existing?.recentDailyLogs,
      updatedAtIso: nowIso,
    };

    vault.inverters[id] = rec;
    imported += 1;
  }

  saveVault(vault);
  return { imported, skipped };
}

async function importExcelBuffer(
  kind: ServerExcelKind,
  buffer: Buffer
): Promise<{ imported: number; skipped: number }> {
  const rows = await readWorkbookRows(buffer);
  if (kind === 'inverters') {
    const res = applyInvertersFromParsedRows(rows);
    await writeAllExcelFilesToDisk();
    return res;
  }
  if (kind === 'customers') {
    const mapped = rows.map((r) => ({
      mobileNumber: pickCell(r, ['Mobile Number', 'mobileNumber', 'mobile']),
      displayName: pickCell(r, ['Customer Name', 'displayName', 'name']),
      active: pickCell(r, ['Active (Yes/No)', 'active', 'status']) || 'Yes',
      pinLast2: pickCell(r, ['PIN Last 2', 'pinLast2']),
      newPin: pickCell(r, ['New 6-Digit PIN (blank=keep)', 'newPin', 'pin']),
      email: pickCell(r, ['Email', 'email']),
      address: pickCell(r, ['Address', 'address']),
      city: pickCell(r, ['City', 'city']),
      state: pickCell(r, ['State', 'state']),
      discomName: pickCell(r, ['DISCOM', 'discomName']),
      consumerNumber: pickCell(r, ['USC / Consumer No', 'consumerNumber', 'usc']),
      plantName: pickCell(r, ['Assigned Plant Name', 'plantName']),
      plantBrand: pickCell(r, ['Inverter Brand', 'plantBrand', 'brand']),
      installedCapacityKwp: pickCell(r, ['Capacity (kWp)', 'installedCapacityKwp']),
      stationId: pickCell(r, ['Station ID', 'stationId']),
      inverterSerial: pickCell(r, ['Inverter Serial', 'inverterSerial']),
      loggerSerial: pickCell(r, ['Logger Serial', 'loggerSerial']),
      exportTariffInr: pickCell(r, ['Export Tariff (INR)', 'exportTariffInr']),
      phaseType: pickCell(r, ['Phase Type', 'phaseType']),
      tariffCategory: pickCell(r, ['Tariff Category', 'tariffCategory']),
      installationDate: pickCell(r, ['Installation Date', 'installationDate']),
      panelBrand: pickCell(r, ['Panel Brand', 'panelBrand']),
      inverterModel: pickCell(r, ['Inverter Model', 'inverterModel']),
      notes: pickCell(r, ['Notes', 'notes']),
    }));
    const res = applyCustomersFromExcelRows(mapped);
    await writeAllExcelFilesToDisk();
    return res;
  }

  const mapped = rows.map((r) => ({
    mobileNumber: pickCell(r, ['Mobile Number', 'mobileNumber', 'mobile']),
    employeeId: pickCell(r, ['Employee ID', 'employeeId']),
    fullName: pickCell(r, ['Full Name', 'fullName', 'name']),
    active: pickCell(r, ['Active (Yes/No)', 'active', 'status']) || 'Yes',
    pinLast2: pickCell(r, ['PIN Last 2', 'pinLast2']),
    newPin: pickCell(r, ['New 6-Digit PIN (blank=keep)', 'newPin', 'pin']),
    email: pickCell(r, ['Email', 'email']),
    designation: pickCell(r, ['Designation', 'designation']),
    department: pickCell(r, ['Department', 'department']),
    branch: pickCell(r, ['Branch', 'branch']),
    territory: pickCell(r, ['Territory', 'territory']),
    reportingManager: pickCell(r, ['Reporting Manager', 'reportingManager']),
    joiningDate: pickCell(r, ['Joining Date', 'joiningDate']),
    shiftTiming: pickCell(r, ['Shift Timing', 'shiftTiming']),
    certification: pickCell(r, ['Certification', 'certification']),
    allowedModules: pickCell(r, ['Allowed Modules (| separated)', 'allowedModules']),
    notes: pickCell(r, ['Notes', 'notes']),
  }));
  const res = applyEmployeesFromExcelRows(mapped);
  await writeAllExcelFilesToDisk();
  return res;
}

// ============================================================================
// PUBLIC PROJECTION & LIVE SERVER SYNC ENGINE
// ============================================================================

function findLinkedCustomer(
  inv: ServerInverterStoredRecord,
  customers: DirectoryCustomerRecord[]
): DirectoryCustomerRecord | undefined {
  if (inv.customerMobile) {
    const byMob = customers.find((c) => c.mobileNumber === inv.customerMobile);
    if (byMob) return byMob;
  }
  return customers.find((c) => {
    const p = c.assignedPlant;
    if (!p) return false;
    if (p.id && p.id === inv.id) return true;
    if (inv.stationId && p.stationId && p.stationId.toLowerCase() === inv.stationId.toLowerCase()) {
      return true;
    }
    if (
      inv.inverterSerial &&
      p.inverterSerial &&
      p.inverterSerial.toLowerCase() === inv.inverterSerial.toLowerCase()
    ) {
      return true;
    }
    if (
      inv.loggerSerial &&
      p.loggerSerial &&
      p.loggerSerial.toLowerCase() === inv.loggerSerial.toLowerCase()
    ) {
      return true;
    }
    return false;
  });
}

function toPublicInverter(
  inv: ServerInverterStoredRecord,
  customers: DirectoryCustomerRecord[]
): PublicServerInverterRecord {
  const linked = findLinkedCustomer(inv, customers);
  return {
    id: inv.id,
    plantName: inv.plantName,
    brand: inv.brand,
    authMode: inv.authMode,
    portalUsername: inv.portalUsername,
    hasSavedPassword: Boolean(inv.encryptedSecret),
    regionUrl: inv.regionUrl,
    stationId: inv.stationId,
    inverterSerial: inv.inverterSerial,
    loggerSerial: inv.loggerSerial,
    installedCapacityKwp: inv.installedCapacityKwp,
    exportTariffInr: inv.exportTariffInr,
    meterMode: inv.meterMode,
    autoSyncMinutes: inv.autoSyncMinutes,
    active: inv.active,
    customerMobile: inv.customerMobile || linked?.mobileNumber,
    customerName: inv.customerName || linked?.displayName,
    customerEmail: inv.customerEmail || linked?.email,
    locationAddress: inv.locationAddress || linked?.address,
    city: inv.city || linked?.city,
    state: inv.state || linked?.state,
    latitude: inv.latitude,
    longitude: inv.longitude,
    discomName: inv.discomName || linked?.discomName,
    consumerNumber: inv.consumerNumber || linked?.consumerNumber,
    tariffCategory: inv.tariffCategory || linked?.tariffCategory,
    phaseType: inv.phaseType || linked?.phaseType,
    installationDate: inv.installationDate || linked?.installationDate,
    panelBrand: inv.panelBrand || linked?.panelBrand,
    inverterModel:
      inv.inverterModel || inv.extendedTelemetry?.inverterModel || linked?.inverterModel,
    notes: inv.notes || linked?.notes,
    hasSyncedData: inv.hasSyncedData,
    todayDateKey: inv.todayDateKey,
    todayGenKwh: inv.todayGenKwh,
    livePowerKw: inv.livePowerKw,
    todayUsageKwh: inv.todayUsageKwh,
    todayExportKwh: inv.todayExportKwh,
    todayImportKwh: inv.todayImportKwh,
    lifetimeKwh: inv.lifetimeKwh,
    hasSmartMeter: inv.hasSmartMeter,
    lastSyncedAtIso: inv.lastSyncedAtIso,
    lastSyncedAtIst: inv.lastSyncedAtIst,
    statusNote: inv.statusNote,
    extendedTelemetry: inv.extendedTelemetry,
    recentDailyLogs: inv.recentDailyLogs,
    updatedAtIso: inv.updatedAtIso,
  };
}

function customerOwnsInverter(
  inv: ServerInverterStoredRecord,
  customerMobile: string,
  customerRec?: DirectoryCustomerRecord
): boolean {
  if (inv.customerMobile && inv.customerMobile === customerMobile) return true;
  const p = customerRec?.assignedPlant;
  if (!p) return false;
  if (p.id && p.id === inv.id) return true;
  if (p.stationId && inv.stationId && p.stationId.toLowerCase() === inv.stationId.toLowerCase()) {
    return true;
  }
  if (
    p.inverterSerial &&
    inv.inverterSerial &&
    p.inverterSerial.toLowerCase() === inv.inverterSerial.toLowerCase()
  ) {
    return true;
  }
  if (
    p.loggerSerial &&
    inv.loggerSerial &&
    p.loggerSerial.toLowerCase() === inv.loggerSerial.toLowerCase()
  ) {
    return true;
  }
  return false;
}

/**
 * Syncs a single server-stored inverter live from its manufacturer cloud portal using
 * the encrypted password/API secret stored on the server — NEVER asks the Employee/Customer for a password.
 */
async function syncSingleServerInverterLive(
  inv: ServerInverterStoredRecord
): Promise<{
  ok: boolean;
  inverter: ServerInverterStoredRecord;
  discoveredPlants?: DiscoveredCloudPlant[];
  error?: string;
}> {
  const secret = decryptSecret(inv.encryptedSecret);
  if (!inv.portalUsername || !secret) {
    return {
      ok: false,
      inverter: inv,
      error: `No saved portal credentials on server for "${inv.plantName}". Admin can add them once in Admin → Inverters & Excel.`,
    };
  }

  const resp = await runCloudPortalAdapter(inv.brand, {
    authMode: inv.authMode,
    username: inv.portalUsername,
    password: secret,
    apiKey: inv.authMode === 'api' ? inv.portalUsername : undefined,
    apiSecret: inv.authMode === 'api' ? secret : undefined,
    stationId: inv.stationId,
    inverterSerial: inv.inverterSerial,
    loggerSerial: inv.loggerSerial,
    region: inv.regionUrl,
  });

  if (!resp.ok || !resp.telemetry) {
    return {
      ok: false,
      inverter: inv,
      discoveredPlants: resp.discoveredPlants,
      error: resp.error || resp.message || `Live sync failed for ${inv.plantName}.`,
    };
  }

  const t = resp.telemetry;
  const nowIso = t.syncedAtIso || new Date().toISOString();
  const dateKey = t.dateKey || getTodayDateKeyIst();

  const logsMap = new Map<string, InverterDailyLog>();
  for (const prevLog of inv.recentDailyLogs || []) {
    logsMap.set(prevLog.dateKey, prevLog);
  }
  if (Array.isArray(resp.historicalDailyLogs)) {
    for (const h of resp.historicalDailyLogs) {
      if (!h || !/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(h.dateKey)) continue;
      logsMap.set(h.dateKey, {
        dateKey: h.dateKey,
        plantId: inv.id,
        generationKwh: Number(Math.max(0, h.generationKwh).toFixed(2)),
        consumptionKwh: h.consumptionKwh,
        exportKwh: h.exportKwh,
        importKwh: h.importKwh,
        peakPowerKw: h.peakPowerKw,
        hasSmartMeter: Boolean(
          h.consumptionKwh !== undefined ||
            h.exportKwh !== undefined ||
            h.importKwh !== undefined
        ),
        syncSource: 'cloud_api',
        recordedAtIso: nowIso,
        visibility: 'public',
      });
    }
  }
  logsMap.set(dateKey, {
    dateKey,
    plantId: inv.id,
    generationKwh: t.todayGenKwh,
    consumptionKwh: t.todayUsageKwh,
    exportKwh: t.todayExportKwh,
    importKwh: t.todayImportKwh,
    peakPowerKw: t.livePowerKw,
    hasSmartMeter: t.hasSmartMeter,
    syncSource: 'cloud_api',
    recordedAtIso: nowIso,
    visibility: 'public',
  });

  const sortedLogs = Array.from(logsMap.values())
    .sort((a, b) => b.dateKey.localeCompare(a.dateKey))
    .slice(0, 60);

  const updated: ServerInverterStoredRecord = {
    ...inv,
    plantName: resp.detectedPlantName || inv.plantName,
    stationId: resp.detectedStationId || inv.stationId,
    inverterSerial: resp.detectedInverterSerial || inv.inverterSerial,
    loggerSerial: resp.detectedLoggerSerial || inv.loggerSerial,
    installedCapacityKwp:
      typeof resp.detectedCapacityKwp === 'number' && resp.detectedCapacityKwp > 0
        ? Number(resp.detectedCapacityKwp.toFixed(2))
        : inv.installedCapacityKwp,
    inverterModel: resp.detectedModelName || resp.extendedTelemetry?.inverterModel || inv.inverterModel,
    hasSyncedData: true,
    todayDateKey: dateKey,
    todayGenKwh: t.todayGenKwh,
    livePowerKw: t.livePowerKw,
    todayUsageKwh: t.todayUsageKwh,
    todayExportKwh: t.todayExportKwh,
    todayImportKwh: t.todayImportKwh,
    lifetimeKwh: t.lifetimeKwh ?? inv.lifetimeKwh,
    hasSmartMeter: t.hasSmartMeter,
    lastSyncedAtIso: nowIso,
    lastSyncedAtIst: t.syncedAtIst || formatIstNow(),
    statusNote: t.statusNote || resp.message || 'Server Auto-Sync Live',
    extendedTelemetry: resp.extendedTelemetry
      ? { ...(inv.extendedTelemetry || {}), ...resp.extendedTelemetry }
      : inv.extendedTelemetry,
    recentDailyLogs: sortedLogs,
    updatedAtIso: nowIso,
  };

  return { ok: true, inverter: updated, discoveredPlants: resp.discoveredPlants };
}

function getExcelFileMetadata(kind: ServerExcelKind, rowCount: number) {
  const fileName = EXCEL_FILES[kind];
  const activeDir = getActiveDataDir();
  const fullPath = resolveConfinedFilePath(activeDir, fileName);
  let exists = false;
  let sizeBytes = 0;
  let updatedAtIso = '';
  try {
    if (fs.existsSync(fullPath)) {
      const stat = fs.statSync(fullPath);
      exists = true;
      sizeBytes = stat.size;
      updatedAtIso = stat.mtime.toISOString();
    }
  } catch {
    // Ignore stat errors
  }
  return {
    kind,
    fileName,
    filePath: fullPath,
    exists,
    sizeBytes,
    rowCount,
    updatedAtIso,
  };
}

function upsertInverterFromPayload(
  body: Record<string, unknown>,
  vault: InverterVaultStoreData
): ServerInverterStoredRecord {
  const brand = normalizeBrand(body.brand);
  const stationId = clampStr(body.stationId, 80) || undefined;
  const inverterSerial = clampStr(body.inverterSerial, 80) || undefined;
  const loggerSerial = clampStr(body.loggerSerial, 80) || undefined;
  const plantName = clampStr(body.plantName, 100) || `${brand.toUpperCase()} Solar Plant`;
  const rawId = clampStr(body.id, 96).replace(/[^a-zA-Z0-9_-]+/g, '_');
  const id = rawId || toSafeInverterId(brand, stationId || inverterSerial || loggerSerial, plantName);

  const existing = vault.inverters[id];
  const authMode: InverterAuthMode = body.authMode === 'api' ? 'api' : 'website';
  const portalUsername = clampStr(body.portalUsername ?? body.username ?? body.apiKey, 140) || existing?.portalUsername || '';
  const rawPassword = clampStr(body.portalPassword ?? body.password ?? body.apiSecret, 200);
  const encryptedSecret = rawPassword ? encryptSecret(rawPassword) : existing?.encryptedSecret;
  const customerMobile = normalizeMobile(body.customerMobile);
  const nowIso = new Date().toISOString();

  const record: ServerInverterStoredRecord = {
    ...(existing || {}),
    id,
    plantName,
    brand,
    authMode,
    portalUsername,
    encryptedSecret,
    regionUrl: clampStr(body.regionUrl ?? body.region, 200) || existing?.regionUrl,
    stationId: stationId ?? existing?.stationId,
    inverterSerial: inverterSerial ?? existing?.inverterSerial,
    loggerSerial: loggerSerial ?? existing?.loggerSerial,
    installedCapacityKwp: Number(
      clampNum(body.installedCapacityKwp ?? existing?.installedCapacityKwp ?? 5, 0.1, 50000, 5).toFixed(2)
    ),
    exportTariffInr: Number(
      clampNum(body.exportTariffInr ?? existing?.exportTariffInr ?? 3.1, 0, 50, 3.1).toFixed(2)
    ),
    meterMode:
      typeof body.meterMode === 'string' && VALID_METER_MODES.has(body.meterMode as InverterMeterMode)
        ? (body.meterMode as InverterMeterMode)
        : existing?.meterMode || 'auto',
    autoSyncMinutes: (VALID_AUTO_SYNC.has(Number(body.autoSyncMinutes))
      ? Number(body.autoSyncMinutes)
      : existing?.autoSyncMinutes ?? 15) as 0 | 5 | 15 | 30 | 60,
    active: body.active === undefined ? existing?.active ?? true : Boolean(body.active),
    customerMobile: customerMobile.length === 10 ? customerMobile : (body.customerMobile === '' ? undefined : existing?.customerMobile),
    customerName: clampStr(body.customerName, 120) || (body.customerName === '' ? undefined : existing?.customerName),
    customerEmail: clampStr(body.customerEmail, 120) || (body.customerEmail === '' ? undefined : existing?.customerEmail),
    locationAddress: clampStr(body.locationAddress, 240) || (body.locationAddress === '' ? undefined : existing?.locationAddress),
    city: clampStr(body.city, 80) || (body.city === '' ? undefined : existing?.city),
    state: clampStr(body.state, 60) || (body.state === '' ? undefined : existing?.state),
    latitude: body.latitude === '' ? undefined : (optCoord(body.latitude, -90, 90) ?? existing?.latitude),
    longitude: body.longitude === '' ? undefined : (optCoord(body.longitude, -180, 180) ?? existing?.longitude),
    discomName: clampStr(body.discomName, 80) || (body.discomName === '' ? undefined : existing?.discomName),
    consumerNumber: clampStr(body.consumerNumber, 40) || (body.consumerNumber === '' ? undefined : existing?.consumerNumber),
    tariffCategory: clampStr(body.tariffCategory, 60) || (body.tariffCategory === '' ? undefined : existing?.tariffCategory),
    phaseType: clampStr(body.phaseType, 40) || (body.phaseType === '' ? undefined : existing?.phaseType),
    installationDate: clampStr(body.installationDate, 24) || (body.installationDate === '' ? undefined : existing?.installationDate),
    panelBrand: clampStr(body.panelBrand, 80) || (body.panelBrand === '' ? undefined : existing?.panelBrand),
    inverterModel: clampStr(body.inverterModel, 80) || (body.inverterModel === '' ? undefined : existing?.inverterModel),
    notes: clampStr(body.notes, 300) || (body.notes === '' ? undefined : existing?.notes),
    hasSyncedData: existing?.hasSyncedData ?? Boolean(body.hasSyncedData),
    todayDateKey: existing?.todayDateKey || clampStr(body.todayDateKey, 16) || getTodayDateKeyIst(),
    todayGenKwh:
      body.todayGenKwh !== undefined
        ? clampNum(body.todayGenKwh, 0, 1000000, existing?.todayGenKwh || 0)
        : existing?.todayGenKwh || 0,
    livePowerKw:
      body.livePowerKw !== undefined
        ? clampNum(body.livePowerKw, 0, 100000, existing?.livePowerKw || 0)
        : existing?.livePowerKw || 0,
    todayUsageKwh:
      body.todayUsageKwh !== undefined
        ? clampNum(body.todayUsageKwh, 0, 1000000, 0)
        : existing?.todayUsageKwh,
    todayExportKwh:
      body.todayExportKwh !== undefined
        ? clampNum(body.todayExportKwh, 0, 1000000, 0)
        : existing?.todayExportKwh,
    todayImportKwh:
      body.todayImportKwh !== undefined
        ? clampNum(body.todayImportKwh, 0, 1000000, 0)
        : existing?.todayImportKwh,
    lifetimeKwh:
      body.lifetimeKwh !== undefined
        ? clampNum(body.lifetimeKwh, 0, 100000000, 0)
        : existing?.lifetimeKwh,
    hasSmartMeter:
      body.hasSmartMeter !== undefined ? Boolean(body.hasSmartMeter) : existing?.hasSmartMeter ?? false,
    lastSyncedAtIso: clampStr(body.lastSyncedAtIso, 40) || existing?.lastSyncedAtIso || nowIso,
    lastSyncedAtIst: clampStr(body.lastSyncedAtIst, 40) || existing?.lastSyncedAtIst || 'Not synced yet',
    statusNote: clampStr(body.statusNote, 180) || existing?.statusNote,
    extendedTelemetry:
      body.extendedTelemetry && typeof body.extendedTelemetry === 'object'
        ? (body.extendedTelemetry as InverterExtendedTelemetry)
        : existing?.extendedTelemetry,
    recentDailyLogs: Array.isArray(body.recentDailyLogs)
      ? (body.recentDailyLogs as InverterDailyLog[]).slice(0, 60)
      : existing?.recentDailyLogs,
    updatedAtIso: nowIso,
  };

  vault.inverters[id] = record;
  return record;
}

// ============================================================================
// EXPRESS ROUTE REGISTRATION
// ============================================================================

export function registerServerExcelVaultRoutes(app: Express): void {
  // Keep customers.xlsx and employees.xlsx automatically updated on disk whenever Admin updates directory
  onLocalDirectoryChanged(() => {
    void writeAllExcelFilesToDisk().catch((err) => {
      console.warn('[ExcelVault] Auto-export Excel warning:', err);
    });
  });

  // Background auto-sync engine for Manager & Above logins + periodic 10-min refresh
  let backgroundFleetSyncInFlight = false;
  let lastBackgroundFleetSyncAtIso = '';
  let lastBackgroundFleetSyncAtMs = 0;

  const formatIstShort = (ms: number): string => {
    try {
      return new Intl.DateTimeFormat('en-IN', {
        timeZone: 'Asia/Kolkata',
        day: '2-digit',
        month: 'short',
        hour: '2-digit',
        minute: '2-digit',
        hour12: true,
      }).format(new Date(ms)) + ' IST';
    } catch {
      return new Date(ms).toISOString();
    }
  };

  const runBackgroundFleetAutoSync = async (reason: string): Promise<number> => {
    if (backgroundFleetSyncInFlight) return 0;
    const vault = loadVault();
    const targets = Object.values(vault.inverters).filter((inv) => inv.active && inv.encryptedSecret);
    if (targets.length === 0) return 0;
    backgroundFleetSyncInFlight = true;
    let syncedCount = 0;
    try {
      for (let i = 0; i < targets.length; i += 4) {
        const batch = targets.slice(i, i + 4);
        const settled = await Promise.all(
          batch.map(async (inv) => {
            try {
              return await syncSingleServerInverterLive(inv);
            } catch (err) {
              return { ok: false, inverter: inv, error: err instanceof Error ? err.message : 'Sync error' };
            }
          })
        );
        for (const item of settled) {
          if (item.ok) {
            syncedCount++;
            vault.inverters[item.inverter.id] = item.inverter;
          }
        }
      }
      if (syncedCount > 0) {
        saveVault(vault);
        await writeAllExcelFilesToDisk();
      }
      lastBackgroundFleetSyncAtMs = Date.now();
      lastBackgroundFleetSyncAtIso = new Date(lastBackgroundFleetSyncAtMs).toISOString();
    } catch (err) {
      console.warn(`[ExcelVault] Background sync (${reason}) warning:`, err);
    } finally {
      backgroundFleetSyncInFlight = false;
    }
    return syncedCount;
  };

  const bgTimer = setInterval(() => {
    void runBackgroundFleetAutoSync('periodic-10m').catch(() => {});
  }, 10 * 60 * 1000);
  if (typeof bgTimer.unref === 'function') bgTimer.unref();

  // Bootstrap all 3 Excel files on disk at startup if missing
  void writeAllExcelFilesToDisk().catch((err) => {
    console.warn('[ExcelVault] Initial Excel bootstrap warning:', err);
  });

  // 1. Admin-Only: Summary of all 3 Server Excel Workbooks + All Managed Inverters
  app.get('/api/server-excel/summary', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    try {
      await writeAllExcelFilesToDisk();
      const dirSnap = getLocalDirectoryRecordsSnapshot();
      const vault = loadVault();
      const inverters = Object.values(vault.inverters)
        .sort((a, b) => a.plantName.localeCompare(b.plantName))
        .map((inv) => toPublicInverter(inv, dirSnap.customers));

      res.json({
        ok: true,
        activeDataDir: getActiveDataDir(),
        excelFiles: {
          inverters: getExcelFileMetadata('inverters', inverters.length),
          customers: getExcelFileMetadata('customers', dirSnap.customers.length),
          employees: getExcelFileMetadata('employees', dirSnap.employees.length),
        },
        inverters,
        updatedAtIso: vault.updatedAtIso,
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Failed to read server Excel storage.',
      });
    }
  });

  // 2. Admin-Only: Download live .xlsx workbook (inverters.xlsx | customers.xlsx | employees.xlsx)
  app.get('/api/server-excel/download/:kind', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    const kind = String(req.params.kind || '').toLowerCase() as ServerExcelKind;
    if (!Object.prototype.hasOwnProperty.call(EXCEL_FILES, kind)) {
      res.status(400).json({ ok: false, error: 'Invalid Excel workbook type.' });
      return;
    }

    try {
      await writeAllExcelFilesToDisk();
      const fileName = EXCEL_FILES[kind];
      const loaded = readBufferFromActiveDrive(fileName);
      if (!loaded) {
        res.status(404).json({ ok: false, error: `${fileName} could not be generated.` });
        return;
      }
      res.setHeader(
        'Content-Type',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
      );
      res.setHeader('Content-Disposition', `attachment; filename="${fileName}"`);
      res.setHeader('Cache-Control', 'no-store');
      res.send(loaded.buffer);
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Failed to generate Excel download.',
      });
    }
  });

  // 3. Admin-Only: Upload edited .xlsx workbook (base64 JSON body) -> imports into server storage
  app.post('/api/server-excel/upload/:kind', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    const kind = String(req.params.kind || '').toLowerCase() as ServerExcelKind;
    if (!Object.prototype.hasOwnProperty.call(EXCEL_FILES, kind)) {
      res.status(400).json({ ok: false, error: 'Invalid Excel workbook type.' });
      return;
    }

    const base64 = typeof req.body?.base64 === 'string' ? req.body.base64.trim() : '';
    if (!base64 || base64.length > 8 * 1024 * 1024) {
      res.status(400).json({ ok: false, error: 'Upload a valid .xlsx Excel file (under 6 MB).' });
      return;
    }

    try {
      const cleaned = base64.includes(',') ? base64.split(',').pop() || '' : base64;
      const buffer = Buffer.from(cleaned, 'base64');
      // Full binary signature, VBA macro, ActiveX/OLE, XXE, EICAR & zip-bomb scan
      const threatCheck = scanXlsxBufferForThreats(buffer, 6 * 1024 * 1024);
      if (!threatCheck.safe) {
        res.status(400).json({
          ok: false,
          error: threatCheck.reason || 'Invalid or unsafe Excel file rejected.',
        });
        return;
      }
      const result = await importExcelBuffer(kind, buffer);
      res.json({
        ok: true,
        kind,
        fileName: EXCEL_FILES[kind],
        ...result,
        message: `Imported ${result.imported} row(s) from ${EXCEL_FILES[kind]} into server storage.`,
      });
    } catch (err) {
      res.status(400).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Could not parse uploaded Excel workbook.',
      });
    }
  });

  // 4. Admin-Only: Reload all 3 .xlsx files directly from Server Disk (after direct editing on PC/Server)
  app.post('/api/server-excel/reload-disk', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    try {
      const summary: Record<string, { imported: number; skipped: number }> = {};
      for (const kind of ['customers', 'employees', 'inverters'] as ServerExcelKind[]) {
        const diskFile = readBufferFromActiveDrive(EXCEL_FILES[kind]);
        if (diskFile && diskFile.buffer.length >= 4 && diskFile.buffer[0] === 0x50) {
          const threatCheck = scanXlsxBufferForThreats(diskFile.buffer, 6 * 1024 * 1024);
          if (!threatCheck.safe) {
            res.status(400).json({
              ok: false,
              error: `${EXCEL_FILES[kind]}: ${threatCheck.reason || 'Unsafe spreadsheet rejected.'}`,
            });
            return;
          }
          summary[kind] = await importExcelBuffer(kind, diskFile.buffer);
        } else {
          summary[kind] = { imported: 0, skipped: 0 };
        }
      }
      res.json({
        ok: true,
        summary,
        message: 'Reloaded edited Excel workbooks from server storage.',
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Failed to reload Excel files from disk.',
      });
    }
  });

  // 5. Admin-Only: Add / Update an Inverter in Server Vault & inverters.xlsx
  app.post('/api/server-inverters', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    try {
      const vault = loadVault();
      const body = (req.body || {}) as Record<string, unknown>;
      const record = upsertInverterFromPayload(body, vault);
      saveVault(vault);
      await writeAllExcelFilesToDisk();
      const dirSnap = getLocalDirectoryRecordsSnapshot();
      res.json({
        ok: true,
        inverter: toPublicInverter(record, dirSnap.customers),
      });
    } catch (err) {
      res.status(400).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Could not save inverter record.',
      });
    }
  });

  // 6. Admin-Only: Delete an Inverter from Server Vault & inverters.xlsx
  app.delete('/api/server-inverters/:id', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    const id = clampStr(req.params.id, 96);
    if (!id || !/^[a-zA-Z0-9_-]+$/.test(id)) {
      res.status(400).json({ ok: false, error: 'Invalid inverter ID.' });
      return;
    }
    const vault = loadVault();
    if (vault.inverters[id]) {
      delete vault.inverters[id];
      saveVault(vault);
      await writeAllExcelFilesToDisk();
    }
    res.json({ ok: true });
  });

  // 7. Admin-Only: Discover & Save ALL Plants from a Manufacturer Portal Account into Server Vault + inverters.xlsx
  app.post('/api/server-inverters/import-from-portal', async (req: Request, res: Response) => {
    if (!verifyAdminBearerHeader(req)) {
      res.status(401).json({ ok: false, error: 'Admin authorization required.' });
      return;
    }
    const body = (req.body || {}) as Record<string, unknown>;
    const brand = normalizeBrand(body.brand);
    const authMode: InverterAuthMode = body.authMode === 'api' ? 'api' : 'website';
    const portalUsername = clampStr(body.portalUsername ?? body.username ?? body.apiKey, 140);
    const portalPassword = clampStr(body.portalPassword ?? body.password ?? body.apiSecret, 200);
    const regionUrl = clampStr(body.regionUrl ?? body.region, 200) || undefined;
    const customerMobile = normalizeMobile(body.customerMobile);

    if (!portalUsername || !portalPassword) {
      res.status(400).json({
        ok: false,
        error: 'Enter portal username/API key and password/API secret to discover plants.',
      });
      return;
    }

    try {
      const resp = await runCloudPortalAdapter(brand, {
        authMode,
        username: portalUsername,
        password: portalPassword,
        apiKey: authMode === 'api' ? portalUsername : undefined,
        apiSecret: authMode === 'api' ? portalPassword : undefined,
        region: regionUrl,
      });

      const discovered = Array.isArray(resp.discoveredPlants) ? resp.discoveredPlants : [];
      const vault = loadVault();
      const saved: ServerInverterStoredRecord[] = [];

      if (discovered.length > 0) {
        for (const dp of discovered) {
          const rec = upsertInverterFromPayload(
            {
              brand,
              authMode,
              portalUsername,
              portalPassword,
              regionUrl,
              plantName: dp.plantName,
              stationId: dp.stationId,
              inverterSerial: dp.inverterSerial,
              loggerSerial: dp.loggerSerial,
              installedCapacityKwp: dp.capacityKwp ?? 5,
              locationAddress: dp.address,
              inverterModel: dp.inverterModel,
              customerMobile: customerMobile.length === 10 ? customerMobile : undefined,
              hasSyncedData: dp.todayGenKwh !== undefined || dp.livePowerKw !== undefined,
              todayGenKwh: dp.todayGenKwh ?? 0,
              livePowerKw: dp.livePowerKw ?? 0,
              lifetimeKwh: dp.lifetimeKwh,
              hasSmartMeter: Boolean(dp.hasSmartMeter),
              todayUsageKwh: dp.todayUsageKwh,
              todayExportKwh: dp.todayExportKwh,
              todayImportKwh: dp.todayImportKwh,
              lastSyncedAtIso: new Date().toISOString(),
              lastSyncedAtIst: formatIstNow(),
              statusNote: dp.status || 'Imported from Portal',
              active: true,
            },
            vault
          );
          saved.push(rec);
        }
      } else if (resp.ok && resp.telemetry) {
        const t = resp.telemetry;
        const rec = upsertInverterFromPayload(
          {
            brand: resp.detectedBrand || brand,
            authMode,
            portalUsername,
            portalPassword,
            regionUrl,
            plantName: resp.detectedPlantName || `${brand.toUpperCase()} Plant`,
            stationId: resp.detectedStationId,
            inverterSerial: resp.detectedInverterSerial,
            loggerSerial: resp.detectedLoggerSerial,
            installedCapacityKwp: resp.detectedCapacityKwp ?? 5,
            inverterModel: resp.detectedModelName || resp.extendedTelemetry?.inverterModel,
            customerMobile: customerMobile.length === 10 ? customerMobile : undefined,
            hasSyncedData: true,
            todayDateKey: t.dateKey,
            todayGenKwh: t.todayGenKwh,
            livePowerKw: t.livePowerKw,
            lifetimeKwh: t.lifetimeKwh,
            hasSmartMeter: t.hasSmartMeter,
            todayUsageKwh: t.todayUsageKwh,
            todayExportKwh: t.todayExportKwh,
            todayImportKwh: t.todayImportKwh,
            lastSyncedAtIso: t.syncedAtIso,
            lastSyncedAtIst: t.syncedAtIst,
            statusNote: t.statusNote || resp.message,
            extendedTelemetry: resp.extendedTelemetry,
            active: true,
          },
          vault
        );
        saved.push(rec);
      } else {
        res.status(200).json({
          ok: false,
          error: resp.error || resp.message || 'No plants found with these portal credentials.',
        });
        return;
      }

      saveVault(vault);
      await writeAllExcelFilesToDisk();
      const dirSnap = getLocalDirectoryRecordsSnapshot();
      res.json({
        ok: true,
        importedCount: saved.length,
        inverters: saved.map((s) => toPublicInverter(s, dirSnap.customers)),
        message: `Imported ${saved.length} plant(s) and saved credentials securely on server.`,
      });
    } catch (err) {
      res.status(500).json({
        ok: false,
        error: err instanceof Error ? err.message : 'Portal import failed.',
      });
    }
  });

  // 8. Role-Scoped (Employee / Customer / Admin): Fetch Server-Stored Inverters based on Login
  app.post('/api/server-inverters/fleet', (req: Request, res: Response) => {
    const isAdmin = Boolean(verifyAdminBearerHeader(req));
    const actor = isAdmin
      ? null
      : resolveServerRoleActor({
          role: req.body?.role,
          ticketHash: req.body?.ticketHash,
          mobileNumber: req.body?.mobileNumber,
        });

    if (!isAdmin && !actor) {
      res.status(401).json({ ok: false, error: 'Valid login session required.' });
      return;
    }

    const dirSnap = getLocalDirectoryRecordsSnapshot();
    const vault = loadVault();
    const allActive = Object.values(vault.inverters)
      .filter((inv) => inv.active)
      .sort((a, b) => a.plantName.localeCompare(b.plantName));

    if (isAdmin || actor?.role === 'employee') {
      const designation = isAdmin ? 'Admin' : actor?.employeeRecord?.designation || '';
      const isManagerOrAbove = isAdmin || isManagerOrAboveDesignation(designation);
      if (isManagerOrAbove && !backgroundFleetSyncInFlight) {
        if (Date.now() - lastBackgroundFleetSyncAtMs > 2 * 60 * 1000) {
          void runBackgroundFleetAutoSync(`login:${actor?.mobileNumber || 'admin'}`).catch(() => {});
        }
      }
      res.json({
        ok: true,
        role: isAdmin ? 'admin' : 'employee',
        isManagerOrAbove,
        autoBackgroundSyncEnabled: isManagerOrAbove,
        serverBackgroundSyncAtIso: lastBackgroundFleetSyncAtIso || undefined,
        serverBackgroundSyncAtIst: lastBackgroundFleetSyncAtMs > 0 ? formatIstShort(lastBackgroundFleetSyncAtMs) : undefined,
        inverters: allActive.map((inv) => toPublicInverter(inv, dirSnap.customers)),
        updatedAtIso: vault.updatedAtIso,
      });
      return;
    }

    // Customer: strictly return ONLY their own linked plant(s)
    const owned = allActive.filter((inv) =>
      customerOwnsInverter(inv, actor!.mobileNumber, actor!.customerRecord)
    );
    res.json({
      ok: true,
      role: 'customer',
      inverters: owned.map((inv) => toPublicInverter(inv, dirSnap.customers)),
      updatedAtIso: vault.updatedAtIso,
    });
  });

  // 9. Role-Scoped (Employee / Customer / Admin): Passwordless Live Refresh using Server-Stored Credentials
  app.post('/api/server-inverters/sync-live', async (req: Request, res: Response) => {
    const isAdmin = Boolean(verifyAdminBearerHeader(req));
    const actor = isAdmin
      ? null
      : resolveServerRoleActor({
          role: req.body?.role,
          ticketHash: req.body?.ticketHash,
          mobileNumber: req.body?.mobileNumber,
        });

    if (!isAdmin && !actor) {
      res.status(401).json({ ok: false, error: 'Valid login session required.' });
      return;
    }

    const requestedId = clampStr(req.body?.inverterId, 96);
    const syncAll = Boolean(req.body?.syncAll) || !requestedId;

    const dirSnap = getLocalDirectoryRecordsSnapshot();
    const vault = loadVault();
    const activeList = Object.values(vault.inverters).filter((inv) => inv.active);

    let targets: ServerInverterStoredRecord[] = [];
    if (isAdmin || actor?.role === 'employee') {
      targets =
        requestedId && !syncAll
          ? activeList.filter((i) => i.id === requestedId)
          : activeList;
    } else {
      // Customer can ONLY live-sync their own assigned plant(s)
      const owned = activeList.filter((inv) =>
        customerOwnsInverter(inv, actor!.mobileNumber, actor!.customerRecord)
      );
      targets = requestedId ? owned.filter((i) => i.id === requestedId) : owned;
    }

    if (targets.length === 0) {
      res.json({
        ok: true,
        syncedCount: 0,
        failedCount: 0,
        errors: [],
        inverters: [],
        message: 'No matching server-configured inverters found for this account.',
      });
      return;
    }

    // Sync in small parallel batches of 4 so refresh is fast without hammering portals
    const errors: Array<{ inverterId: string; plantName: string; error: string }> = [];
    let syncedCount = 0;

    for (let i = 0; i < targets.length; i += 4) {
      const batch = targets.slice(i, i + 4);
      const settled = await Promise.all(
        batch.map(async (inv) => {
          try {
            return await syncSingleServerInverterLive(inv);
          } catch (err) {
            return {
              ok: false,
              inverter: inv,
              error: err instanceof Error ? err.message : 'Live sync error',
            };
          }
        })
      );

      for (const item of settled) {
        if (item.ok) {
          vault.inverters[item.inverter.id] = item.inverter;
          syncedCount += 1;
        } else if (item.error) {
          errors.push({
            inverterId: item.inverter.id,
            plantName: item.inverter.plantName,
            error: item.error,
          });
        }
      }
    }

    if (syncedCount > 0) {
      saveVault(vault);
      // Persist latest live values back into inverters.xlsx asynchronously
      void writeAllExcelFilesToDisk().catch(() => {});
    }

    const updatedScope =
      isAdmin || actor?.role === 'employee'
        ? Object.values(vault.inverters)
            .filter((i) => i.active)
            .sort((a, b) => a.plantName.localeCompare(b.plantName))
        : Object.values(vault.inverters)
            .filter(
              (i) => i.active && customerOwnsInverter(i, actor!.mobileNumber, actor!.customerRecord)
            )
            .sort((a, b) => a.plantName.localeCompare(b.plantName));

    res.json({
      ok: true,
      syncedCount,
      failedCount: errors.length,
      errors,
      inverters: updatedScope.map((inv) => toPublicInverter(inv, dirSnap.customers)),
      syncedAtIso: new Date().toISOString(),
      syncedAtIst: formatIstNow(),
    });
  });

  // 10. Employee One-Time Save: When an Employee connects a portal once, save credentials securely on Server so they never re-enter the password
  app.post('/api/server-inverters/save-from-employee', async (req: Request, res: Response) => {
    const actor = resolveServerRoleActor({
      role: req.body?.role,
      ticketHash: req.body?.ticketHash,
      mobileNumber: req.body?.mobileNumber,
    });
    if (!actor || actor.role !== 'employee') {
      res.status(401).json({ ok: false, error: 'Employee session required.' });
      return;
    }

    const items = Array.isArray(req.body?.plants)
      ? (req.body.plants as Array<Record<string, unknown>>).slice(0, 100)
      : req.body?.plant && typeof req.body.plant === 'object'
      ? [req.body.plant as Record<string, unknown>]
      : [];

    if (items.length === 0) {
      res.status(400).json({ ok: false, error: 'No inverter plant payload provided.' });
      return;
    }

    const vault = loadVault();
    const saved: ServerInverterStoredRecord[] = [];
    for (const item of items) {
      const rec = upsertInverterFromPayload(item, vault);
      saved.push(rec);
    }
    saveVault(vault);
    await writeAllExcelFilesToDisk();

    const isManagerOrAbove = isManagerOrAboveDesignation(actor.employeeRecord?.designation || '');
    if (saved.some((s) => Boolean(s.encryptedSecret))) {
      void runBackgroundFleetAutoSync(`new-plant:${actor.mobileNumber}`).catch(() => {});
    }
    const dirSnap = getLocalDirectoryRecordsSnapshot();
    res.json({
      ok: true,
      savedCount: saved.length,
      isManagerOrAbove,
      inverters: saved.map((s) => toPublicInverter(s, dirSnap.customers)),
    });
  });
}
