import 'dotenv/config';
import express from 'express';
import path from 'path';
import fs from 'fs';
import crypto from 'crypto';
import dns from 'dns';
import net from 'net';
import { GoogleGenAI, ThinkingLevel, Type } from '@google/genai';
import { parseLoggerPayload } from './src/utils/loggerPayloadParser.ts';
import {
  handleInverterPortalSync,
  handleInverterPortalPing,
} from './src/server/cloudPortalSync.ts';
import { registerLocalDirectoryRoutes } from './src/server/localDirectoryStore.ts';
import { registerServerExcelVaultRoutes } from './src/server/excelVaultStore.ts';
import { registerLocalSyncRoutes } from './src/server/localSyncStore.ts';
import { bootstrapProStorageFolders, registerMediaAndOrgSyncRoutes } from './src/server/mediaOrgSync.ts';
import { registerFirebaseAuthBridgeRoutes } from './src/server/firebaseAuthBridge.ts';

const PORT = Number(process.env.PORT || 3001);
const TGSPDCL_API_KEY = 'TGSWpDcL2025XkNpMqRvFzAcYeUhBsJ3';

// Strict allowlist of official DISCOM government portals to prevent SSRF
const ALLOWED_DISCOM_ORIGINS = new Set([
  'https://tgsouthernpower.org',
  'https://www.tgsouthernpower.org',
  'https://webportal.tgsouthernpower.org',
  'https://pg2.tgsouthernpower.org',
  'https://tgnpdcl.com',
  'https://www.tgnpdcl.com',
  'https://portal.tgnpdcl.com',
  'https://services.tgnpdcl.com',
  'http://210.212.223.83:9000',
  'https://vas.easebuzz.in',
  'https://layer.easebuzz.in',
  'https://www.apspdcl.in',
  'https://apspdcl.in',
  'https://www.apeasternpower.com',
  'https://apeasternpower.com',
  'https://www.apcpdcl.in',
  'https://portal.apcpdcl.in',
  'https://www.tpcentralodisha.com',
  'https://portal.tpcentralodisha.com',
  'https://www.tpwesternodisha.com',
  'https://www.tpwodl.com',
  'https://www.tpnorthernodisha.com',
  'https://www.tpnodl.com',
  'https://www.tpsouthernodisha.com',
  'https://cspdcl.co.in',
  'https://www.cspdcl.co.in',
  'https://chdengineering.gov.in',
  'https://sampark.chd.nic.in',
]);

// Default official portal URL per DISCOM ID so mobile/Flutter clients don't fail if portalUrl is omitted
const DEFAULT_DISCOM_PORTAL_URLS: Record<string, string> = {
  tgspdcl: 'https://tgsouthernpower.org',
  tsspdcl: 'https://tgsouthernpower.org',
  tgnpdcl: 'https://tgnpdcl.com',
  tsnpdcl: 'https://tgnpdcl.com',
  apspdcl: 'https://www.apspdcl.in',
  apepdcl: 'https://www.apeasternpower.com',
  apcpdcl: 'https://www.apcpdcl.in',
  tpcodl: 'https://www.tpcentralodisha.com',
  tpnodl: 'https://www.tpnodl.com',
  tpsodl: 'https://www.tpsouthernodisha.com',
  tpwodl: 'https://www.tpwesternodisha.com',
  cspdcl: 'https://cspdcl.co.in',
  chd: 'https://chdengineering.gov.in',
  chandigarh: 'https://chdengineering.gov.in',
};

// Server-side multi-state Service / USC Number validation regexes
const SERVER_SERVICE_REGEXES: Record<string, RegExp> = {
  telangana: /^(?:[0-9]{8,12}|(?:TG|TS|SC|USC|UKSC|HYD|RR|WGL|KRM|NZB|KHM|ADB|JGT)[0-9]{6,12})$/,
  andhra_pradesh:
    /^(?:[0-9]{8}|[0-9]{12,16}|[0-9]{5}[A-Z0-9]{8}|[A-Z0-9]{16}|(?:AP|VJA|VSP|TPT|GNT|RJY|ELR|KDP|NLR|USC|UKSC|SC)[0-9]{6,13})$/,
  odissa: /^(?:[0-9]{11,12}|(?:TPC|TPW|TPN|TPS|OD|OR|CA)[0-9]{8,12})$/,
  odisha: /^(?:[0-9]{11,12}|(?:TPC|TPW|TPN|TPS|OD|OR|CA)[0-9]{8,12})$/,
  chhattisgarh: /^(?:[0-9]{8,12}|(?:CG|CSPDCL|BP)[0-9]{6,12})$/,
  chandigarh: /^(?:[0-9]{5,10}|(?:CED|CHD|CH)[0-9]{4,8}|[XZ][0-9]{3,5}[A-Z][0-9]{4,7})$/,
};

const BROWSER_HEADERS = {
  'User-Agent':
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
  Accept: 'text/html,application/json,application/xhtml+xml;q=0.9,*/*;q=0.8',
  'Accept-Language': 'en-IN,en;q=0.9',
};

const MONTH_NAMES = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const SEASONAL_CURVES: Record<string, number[]> = {
  telangana: [0.78, 0.86, 1.06, 1.24, 1.36, 1.18, 0.96, 0.94, 0.96, 1.02, 0.86, 0.78],
  andhra_pradesh: [0.80, 0.88, 1.05, 1.22, 1.34, 1.20, 0.98, 0.96, 0.96, 0.98, 0.85, 0.78],
  odissa: [0.74, 0.82, 1.02, 1.22, 1.35, 1.24, 1.00, 0.96, 0.98, 0.98, 0.88, 0.81],
  odisha: [0.74, 0.82, 1.02, 1.22, 1.35, 1.24, 1.00, 0.96, 0.98, 0.98, 0.88, 0.81],
  chhattisgarh: [0.76, 0.84, 1.04, 1.24, 1.36, 1.22, 0.98, 0.94, 0.96, 0.98, 0.86, 0.82],
  chandigarh: [0.88, 0.80, 0.85, 1.05, 1.30, 1.42, 1.34, 1.24, 1.06, 0.80, 0.64, 0.62],
};

interface LivePortalBill {
  consumerName?: string;
  consumerAddress?: string;
  uscno?: string;
  scno?: string;
  circleCode?: string;
  areaName?: string;
  billNo?: string;
  billAmountInr: number;
  currentMonthDemandInr?: number;
  acdAmountDueInr?: number;
  amountPayableInr?: number;
  arrearsInr?: number;
  paidAmountInr?: number;
  unitsKwh: number;
  unitsEstimatedFromDemand?: boolean;
  contractedLoadKw?: number;
  phaseType?: 'single_phase' | 'three_phase';
  serviceVoltageType?: 'LT' | 'HT';
  contractedMdKva?: number;
  voltageKv?: string;
  billedKvah?: number;
  feederName?: string;
  netMeterRecordedUnits?: number;
  categoryCode?: number;
  categoryDecode?: string;
  meterNumber?: string;
  eroName?: string;
  sectionName?: string;
  meterPresentReading?: number;
  meterPrevReading?: number;
  billingDays?: number;
  energyChargeInr?: number;
  fixedChargeInr?: number;
  customerChargeInr?: number;
  electricityDutyInr?: number;
  trueUpChargeInr?: number;
  trueUpFinYear?: string;
  lossGainInr?: number;
  adjustmentInr?: number;
  fromDate?: string;
  toDate?: string;
  billDate?: string;
  dueDate?: string;
  disconnectionDate?: string;
  paidDate?: string;
  masterId?: string;
  viewEbillUrl: string;
  sourcePortal: string;
  isFromHistoryFallback?: boolean;
}

interface ParsedPortalHistoryRow {
  month0?: number;
  year?: number;
  rawMonth?: string;
  unitsKwh: number;
  billAmountInr: number;
  demandInr?: number;
  paidInr?: number;
  openingBalanceInr?: number;
  closingBalanceInr?: number;
  adjustmentInr?: number;
  receiptNo?: string;
  paidDate?: string;
}

interface CaptchaChallenge {
  captchaId: string;
  image: string;
  provider: string;
  hint: string;
}

function extractCookies(resp: Response): string {
  const hdrs = resp.headers as unknown as { getSetCookie?: () => string[] };
  if (typeof hdrs.getSetCookie === 'function') {
    return hdrs
      .getSetCookie()
      .map((c) => c.split(';')[0])
      .filter(Boolean)
      .join('; ');
  }
  const single = resp.headers.get('set-cookie');
  if (!single) return '';
  return single
    .split(/,(?=\s*[A-Za-z0-9_\-]+=)/)
    .map((c) => c.split(';')[0].trim())
    .filter(Boolean)
    .join('; ');
}

function decodeHtmlEntities(text: string): string {
  return text
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&#39;|&apos;/gi, "'")
    .replace(/&quot;/gi, '"')
    .replace(/&#8377;/g, '₹')
    .replace(/\s+/g, ' ')
    .trim();
}

function stripTags(html: string): string {
  return decodeHtmlEntities(
    html
      .replace(/<script[\s\S]*?<\/script>/gi, ' ')
      .replace(/<style[\s\S]*?<\/style>/gi, ' ')
      .replace(/<[^>]+>/g, ' ')
  );
}

function parseMonthYearToken(raw: string): { month0?: number; year?: number } {
  const clean = raw.trim();
  if (!clean) return {};
  const monthIdx = MONTH_NAMES.findIndex((m) =>
    new RegExp(`\\b${m}[a-z]*\\b`, 'i').test(clean)
  );
  if (monthIdx >= 0) {
    // Match explicit 4-digit year first, or 2-digit year right after month name (never leading day digits like "02-Nov-26")
    const fourYr = clean.match(/\b(20\d{2})\b/);
    const afterMonthYr = clean.match(
      new RegExp(`\\b${MONTH_NAMES[monthIdx]}[a-z]*[\\s\\-/']*'?(\\d{2})\\b`, 'i')
    );
    const apostropheYr = clean.match(/'(\d{2})\b/);
    const yrRaw = fourYr?.[1] || afterMonthYr?.[1] || apostropheYr?.[1];
    let year: number | undefined;
    if (yrRaw) {
      const yNum = parseInt(yrRaw, 10);
      year = yNum < 100 ? 2000 + yNum : yNum;
    }
    return { month0: monthIdx, year };
  }
  // DD/MM/YYYY or DD-MM-YYYY e.g. "02/11/2026"
  const dmyFull = clean.match(/\b(\d{1,2})[-/](\d{1,2})[-/](20\d{2})\b/);
  if (dmyFull) {
    const m = parseInt(dmyFull[2], 10);
    if (m >= 1 && m <= 12) return { month0: m - 1, year: parseInt(dmyFull[3], 10) };
  }
  // YYYY-MM-DD or YYYY/MM/DD
  const ymdFull = clean.match(/\b(20\d{2})[-/](\d{1,2})[-/](\d{1,2})\b/);
  if (ymdFull) {
    const m = parseInt(ymdFull[2], 10);
    if (m >= 1 && m <= 12) return { month0: m - 1, year: parseInt(ymdFull[1], 10) };
  }
  // Numeric formats like "10/2026", "2026-10", "10-2026"
  const ymd = clean.match(/\b(20\d{2})[-/](\d{1,2})\b/);
  if (ymd) {
    const m = parseInt(ymd[2], 10);
    if (m >= 1 && m <= 12) return { month0: m - 1, year: parseInt(ymd[1], 10) };
  }
  const mdy = clean.match(/\b(\d{1,2})[-/](20\d{2})\b/);
  if (mdy) {
    const m = parseInt(mdy[1], 10);
    if (m >= 1 && m <= 12) return { month0: m - 1, year: parseInt(mdy[2], 10) };
  }
  // YYYYMM e.g. 202610
  const yyyymm = clean.match(/^(20\d{2})(0[1-9]|1[0-2])$/);
  if (yyyymm) {
    return { month0: parseInt(yyyymm[2], 10) - 1, year: parseInt(yyyymm[1], 10) };
  }
  return {};
}

function parseServerAnchorMonth(
  anchorYearMonth: string | undefined,
  fallbackYear: number,
  fallbackMonth0: number
): { year: number; month0: number; isCustomAnchor: boolean } {
  if (anchorYearMonth) {
    const m = anchorYearMonth.trim().match(/^(20\d{2})-(0?[1-9]|1[0-2])$/);
    if (m) {
      return {
        year: parseInt(m[1], 10),
        month0: parseInt(m[2], 10) - 1,
        isCustomAnchor: true,
      };
    }
  }
  return { year: fallbackYear, month0: fallbackMonth0, isCustomAnchor: false };
}

function computeServerRollingWindow(
  now: Date = new Date(),
  count: 12 | 13 | 24 = 13,
  anchorYearMonth?: string
) {
  const safeCount: 12 | 13 | 24 = count >= 24 ? 24 : count === 13 ? 13 : 12;
  const formatter = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  });
  const parts = formatter.formatToParts(now);
  const getNum = (type: string, fallback: number) => {
    const val = parts.find((p) => p.type === type)?.value;
    const parsed = val ? parseInt(val, 10) : NaN;
    return Number.isFinite(parsed) ? parsed : fallback;
  };

  const liveYear = getNum('year', now.getUTCFullYear());
  const liveMonth0 = Math.max(0, Math.min(11, getNum('month', now.getUTCMonth() + 1) - 1));
  const day = getNum('day', now.getUTCDate());
  const hour = String(getNum('hour', 12)).padStart(2, '0');
  const minute = String(getNum('minute', 0)).padStart(2, '0');
  const daysInMonth = new Date(liveYear, liveMonth0 + 1, 0).getDate();
  const monthProgressPercent = Math.max(3, Math.min(100, Math.round((day / daysInMonth) * 100)));

  const anchor = parseServerAnchorMonth(anchorYearMonth, liveYear, liveMonth0);

  const slots = [];
  for (let offset = -(safeCount - 1); offset <= 0; offset++) {
    const d = new Date(Date.UTC(anchor.year, anchor.month0 + offset, 15));
    const m0 = d.getUTCMonth();
    const y = d.getUTCFullYear();
    slots.push({
      sequenceNo: offset + safeCount,
      calendarMonth0: m0,
      year: y,
      month: `${MONTH_NAMES[m0]} ${y}`,
      shortLabel: `${MONTH_NAMES[m0]} '${String(y).slice(-2)}`,
      isRunningMonth: offset === 0 || (y === liveYear && m0 === liveMonth0),
    });
  }

  return {
    serverTimestampIso: now.toISOString(),
    serverTimeIst: `${String(day).padStart(2, '0')} ${MONTH_NAMES[liveMonth0]} ${liveYear}, ${hour}:${minute} IST`,
    startMonth: slots[0].month,
    endMonth: slots[slots.length - 1].month,
    totalMonths: safeCount,
    anchorYearMonth: `${anchor.year}-${String(anchor.month0 + 1).padStart(2, '0')}`,
    dayOfMonth: day,
    daysInMonth,
    monthProgressPercent,
    slots,
  };
}

function computeServerStateBill(
  units: number,
  stateId: string,
  category = 'domestic',
  sanctionedLoadKw = 4,
  correctionFactor = 1,
  fixedOffsetInr = 0
): number {
  const applyCorrection = (baseBill: number): number => {
    const safeFactor =
      typeof correctionFactor === 'number' && Number.isFinite(correctionFactor)
        ? Math.max(0.5, Math.min(2.0, correctionFactor))
        : 1;
    const safeOffset =
      typeof fixedOffsetInr === 'number' && Number.isFinite(fixedOffsetInr) ? fixedOffsetInr : 0;
    return Math.max(0, Math.round(baseBill * safeFactor + safeOffset));
  };
  const u = Math.max(0, Math.round(units));
  if (category === 'commercial') {
    const rate =
      stateId === 'telangana'
        ? 9.8
        : stateId === 'andhra_pradesh'
        ? 9.4
        : stateId === 'odissa'
        ? 8.1
        : 6.9;
    const fixedPerKw = stateId === 'chandigarh' ? 110 : 95;
    const fixed = Math.max(1, Math.round(sanctionedLoadKw)) * fixedPerKw;
    const energy = u <= 100 ? u * (rate * 0.88) : 100 * (rate * 0.88) + (u - 100) * rate;
    return applyCorrection(Math.round(energy + fixed + u * 0.06));
  }
  if (stateId === 'telangana') {
    let energy = 0;
    let customerCharge = 40;
    let trueUp = 0;
    if (u <= 50) {
      energy = u * 1.95;
      customerCharge = 40;
    } else if (u <= 200) {
      energy = u * 5.1;
      customerCharge = u <= 100 ? 70 : 90;
      trueUp = Math.round(u <= 100 ? u * 0.11 : 24);
    } else {
      energy =
        Math.min(u, 200) * 5.1 +
        (u > 200 ? Math.min(u - 200, 100) * 7.7 : 0) +
        (u > 300 ? Math.min(u - 300, 100) * 9.0 : 0) +
        (u > 400 ? Math.min(u - 400, 400) * 9.5 : 0) +
        (u > 800 ? (u - 800) * 10.0 : 0);
      customerCharge = 60;
    }
    const fixedCharge = Math.max(1, Math.round(sanctionedLoadKw)) * 10;
    return applyCorrection(Math.round(energy + fixedCharge + customerCharge + u * 0.06 + trueUp));
  }
  if (stateId === 'andhra_pradesh') {
    const energy =
      Math.min(u, 30) * 1.9 +
      (u > 30 ? Math.min(u - 30, 45) * 3.0 : 0) +
      (u > 75 ? Math.min(u - 75, 50) * 4.5 : 0) +
      (u > 125 ? Math.min(u - 125, 100) * 6.0 : 0) +
      (u > 225 ? Math.min(u - 225, 175) * 8.75 : 0) +
      (u > 400 ? (u - 400) * 9.75 : 0);
    return applyCorrection(
      Math.round(energy + Math.max(1, Math.round(sanctionedLoadKw)) * 10 + (u > 200 ? 55 : 35) + u * 0.06)
    );
  }
  if (stateId === 'odissa') {
    const energy =
      Math.min(u, 50) * 3.0 +
      (u > 50 ? Math.min(u - 50, 150) * 4.8 : 0) +
      (u > 200 ? Math.min(u - 200, 200) * 5.8 : 0) +
      (u > 400 ? (u - 400) * 6.2 : 0);
    return applyCorrection(Math.round(energy + Math.max(1, Math.round(sanctionedLoadKw)) * 20 + energy * 0.04));
  }
  const energy =
    Math.min(u, 150) * 2.75 +
    (u > 150 ? Math.min(u - 150, 250) * 4.8 : 0) +
    (u > 400 ? (u - 400) * 5.4 : 0);
  return applyCorrection(Math.round(energy + Math.max(1, Math.round(sanctionedLoadKw)) * 15));
}

function estimateServerUnitsFromBill(
  targetBill: number,
  stateId: string,
  category = 'domestic',
  sanctionedLoadKw = 4,
  correctionFactor = 1,
  fixedOffsetInr = 0
): number {
  if (targetBill <= 50) return 0;
  let lo = 0;
  let hi = 25000;
  for (let i = 0; i < 24; i++) {
    const mid = Math.floor((lo + hi) / 2);
    const est = computeServerStateBill(mid, stateId, category, sanctionedLoadKw, correctionFactor, fixedOffsetInr);
    if (est < targetBill) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

type ServerConnectionNumberType = 'USC' | 'HT' | 'CA' | 'ACCOUNT';

const SERVER_HT_SERVICE_REGEX = /^(?:[A-Z]{2,4}\d{2,7}|HT[A-Z0-9]{3,14})$/;

function normalizeServerConnectionNumber(raw: string): string {
  return raw.toUpperCase().replace(/[\s\-_/.]/g, '').trim();
}

function isValidServerServiceNumber(raw: string, serviceVoltageType?: 'LT' | 'HT'): boolean {
  const normalized = normalizeServerConnectionNumber(raw);
  if (!normalized || /^0+$/.test(normalized) || normalized.length < 5 || normalized.length > 18) {
    return false;
  }
  if (SERVER_HT_SERVICE_REGEX.test(normalized)) {
    return true;
  }
  if (serviceVoltageType === 'HT' && /^[A-Z0-9]{5,18}$/.test(normalized)) {
    return true;
  }
  return Object.values(SERVER_SERVICE_REGEXES).some((rx) => rx.test(normalized));
}

function resolveServerUscParam(
  rawUscInput: string,
  rawServiceInput: string,
  stateHint?: string,
  serviceVoltageType?: 'LT' | 'HT'
): {
  uscNumber: string;
  primaryType: ServerConnectionNumberType;
  primaryTypeLabel: string;
} {
  const raw = rawUscInput.trim() || rawServiceInput.trim();
  const norm = normalizeServerConnectionNumber(raw);
  const isHtFormat =
    serviceVoltageType === 'HT' ||
    /^[A-Z]{3}\d{2,6}$/.test(norm) ||
    /^HT[A-Z0-9]{3,14}$/.test(norm);

  if (isHtFormat) {
    const strippedHt =
      norm.startsWith('HT') && /^HT[A-Z]{3}\d{2,6}$/.test(norm) ? norm.slice(2) : norm;
    return {
      uscNumber: strippedHt,
      primaryType: 'HT',
      primaryTypeLabel: 'HT Service Number (11kV/33kV)',
    };
  }

  const stripped = norm.startsWith('UKSC') || norm.startsWith('USC') ? norm.replace(/^(?:UKSC|USC)/, '') : norm;
  const cleaned = /^\d{6,14}$/.test(stripped) ? stripped : norm;

  if (
    /^(?:TPC|TPW|TPN|TPS|OD|OR|CA)/.test(norm) ||
    ((norm.length === 11 || norm.length === 12) &&
      /^(?:800|810|820|830|200|300|400|100)/.test(norm))
  ) {
    return {
      uscNumber: cleaned,
      primaryType: 'CA',
      primaryTypeLabel: 'USC / CA Number (Odisha)',
    };
  }

  if (
    /^(?:CED|CHD|CH)/.test(norm) ||
    /^[XZ][0-9]{3,5}[A-Z][0-9]{4,7}$/.test(norm) ||
    (/^\d{5,7}$/.test(norm) && stateHint === 'chandigarh')
  ) {
    return {
      uscNumber: cleaned,
      primaryType: 'ACCOUNT',
      primaryTypeLabel: 'USC / Account No (Chandigarh)',
    };
  }

  return {
    uscNumber: cleaned,
    primaryType: 'USC',
    primaryTypeLabel: 'USC Number (Unique Service)',
  };
}

async function generateTgspdclCaptcha(): Promise<CaptchaChallenge | null> {
  try {
    const resp = await fetch('https://tgsouthernpower.org/api/captcha/generate', {
      signal: AbortSignal.timeout(5000),
      headers: {
        ...BROWSER_HEADERS,
        'X-API-Key': TGSPDCL_API_KEY,
        Referer: 'https://tgsouthernpower.org/',
      },
    });
    if (!resp.ok) return null;
    const data = await resp.json();
    if (data?.captchaId && data?.image) {
      return {
        captchaId: String(data.captchaId),
        image: String(data.image),
        provider: 'TGSPDCL',
        hint: 'Enter the security code from TGSPDCL above to fetch your live meter reading & bill.',
      };
    }
    return null;
  } catch {
    return null;
  }
}

function parseTrimmedNumber(v: unknown): number {
  if (typeof v === 'number') return Number.isFinite(v) ? v : 0;
  if (typeof v === 'string') {
    const cleaned = v.replace(/,/g, '').trim();
    if (!cleaned) return 0;
    const n = Number(cleaned);
    return Number.isFinite(n) ? n : 0;
  }
  return 0;
}

function roundRupee2(n: number): number {
  return Number.isFinite(n) ? Math.round(n * 100) / 100 : 0;
}

function formatPortalPaidDate(raw: unknown): string | undefined {
  if (!raw) return undefined;
  const s = String(raw).trim();
  if (!s) return undefined;
  const isoMatch = s.match(/^(20\d{2})-(\d{2})-(\d{2})(?:T|$)/);
  if (isoMatch) {
    return `${isoMatch[3]}-${isoMatch[2]}-${isoMatch[1]}`;
  }
  return s;
}

function dedupeAndMergeHistoryRows(rows: ParsedPortalHistoryRow[]): ParsedPortalHistoryRow[] {
  const byKey = new Map<string, ParsedPortalHistoryRow>();
  const undated: ParsedPortalHistoryRow[] = [];
  for (const r of rows) {
    if (typeof r.year === 'number' && typeof r.month0 === 'number') {
      const k = `${r.year}-${r.month0}`;
      const existing = byKey.get(k);
      if (existing) {
        byKey.set(k, {
          ...existing,
          ...r,
          unitsKwh: r.unitsKwh > 0 ? r.unitsKwh : existing.unitsKwh,
          billAmountInr: r.billAmountInr > 0 ? r.billAmountInr : existing.billAmountInr,
          demandInr: r.demandInr ?? existing.demandInr,
          paidInr: r.paidInr ?? existing.paidInr,
          openingBalanceInr: r.openingBalanceInr ?? existing.openingBalanceInr,
          closingBalanceInr: r.closingBalanceInr ?? existing.closingBalanceInr,
          adjustmentInr: r.adjustmentInr ?? existing.adjustmentInr,
          receiptNo: r.receiptNo || existing.receiptNo,
          paidDate: r.paidDate || existing.paidDate,
        });
      } else {
        byKey.set(k, r);
      }
    } else {
      undated.push(r);
    }
  }
  return sortPortalHistoryChronologically([...byKey.values(), ...undated]);
}

async function fetchTgspdclHtLiveData(
  htscno: string,
  options: { captchaId?: string; captchaAnswer?: string }
): Promise<{
  status: 'fetched' | 'captcha_required' | 'not_found' | 'error';
  portalReachable: boolean;
  httpStatus: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  captchaChallenge: CaptchaChallenge | null;
  message: string;
}> {
  let lookupToken = '';

  // 1. Exchange CAPTCHA answer for X-Lookup-Token when provided
  if (options.captchaId && options.captchaAnswer) {
    try {
      const tokenResp = await fetch('https://tgsouthernpower.org/api/public/lookup-token', {
        method: 'POST',
        signal: AbortSignal.timeout(5500),
        headers: {
          ...BROWSER_HEADERS,
          'Content-Type': 'application/json',
          'X-API-Key': TGSPDCL_API_KEY,
          Origin: 'https://tgsouthernpower.org',
          Referer: 'https://tgsouthernpower.org/',
        },
        body: JSON.stringify({
          captchaId: options.captchaId,
          answer: options.captchaAnswer.trim(),
        }),
      });
      const tokenJson = await tokenResp.json().catch(() => ({}));
      if (!tokenResp.ok || !tokenJson?.token) {
        const freshCaptcha = await generateTgspdclCaptcha();
        return {
          status: 'captcha_required',
          portalReachable: true,
          httpStatus: tokenResp.status,
          livePortalBill: null,
          historyRows: [],
          captchaChallenge: freshCaptcha,
          message:
            tokenJson?.message ||
            'Incorrect TGSPDCL CAPTCHA code. Please enter the new security code below to fetch your HT bill.',
        };
      }
      lookupToken = String(tokenJson.token);
    } catch {
      const freshCaptcha = await generateTgspdclCaptcha();
      return {
        status: 'captcha_required',
        portalReachable: true,
        httpStatus: 0,
        livePortalBill: null,
        historyRows: [],
        captchaChallenge: freshCaptcha,
        message: 'TGSPDCL CAPTCHA verification timed out. Please enter the new security code.',
      };
    }
  }

  const cleanHtScno = htscno.toUpperCase().replace(/[\s\-_/.]/g, '').trim();
  try {
    const resp = await fetch(
      `https://tgsouthernpower.org/api/public/ht-bill-enquiry?htscno=${encodeURIComponent(cleanHtScno)}`,
      {
        signal: AbortSignal.timeout(8000),
        headers: {
          ...BROWSER_HEADERS,
          'X-API-Key': TGSPDCL_API_KEY,
          Origin: 'https://tgsouthernpower.org',
          Referer: 'https://tgsouthernpower.org/',
          ...(lookupToken ? { 'X-Lookup-Token': lookupToken } : {}),
        },
      }
    );

    const rawJson = (await resp.json().catch(() => null)) as Record<string, unknown> | null;

    if (resp.status === 428 || resp.status === 401 || resp.status === 403) {
      const freshCaptcha = await generateTgspdclCaptcha();
      return {
        status: 'captcha_required',
        portalReachable: true,
        httpStatus: resp.status,
        livePortalBill: null,
        historyRows: [],
        captchaChallenge: freshCaptcha,
        message:
          'TGSPDCL HT Bill Enquiry requires the official security code shown below to fetch live HT bill details.',
      };
    }

    if (!resp.ok || !rawJson) {
      const errMsg = String(rawJson?.message || rawJson?.error || '').trim();
      const isNotFound =
        resp.status === 404 ||
        /not\s*found|invalid|no\s*record|does\s*not\s*exist/i.test(errMsg);
      return {
        status: isNotFound ? 'not_found' : 'error',
        portalReachable: resp.status < 500,
        httpStatus: resp.status,
        livePortalBill: null,
        historyRows: [],
        captchaChallenge: null,
        message:
          errMsg ||
          (isNotFound
            ? `No TGSPDCL HT consumer bill found for HT SCNO "${cleanHtScno}". Verify your 3-letter circle code + digits (e.g. HBG123, BJH1234).`
            : `TGSPDCL HT Bill Enquiry returned HTTP ${resp.status}. Please retry or open the official HT portal.`),
      };
    }

    const bill = (
      rawJson.data && typeof rawJson.data === 'object' ? rawJson.data : rawJson
    ) as Record<string, unknown>;
    const header = (bill.header || {}) as Record<string, unknown>;
    const consumer = (bill.consumer || {}) as Record<string, unknown>;
    const readings = Array.isArray(bill.readings)
      ? (bill.readings as Array<Record<string, unknown>>)
      : [];
    const mainConsumption = (bill.mainConsumption || {}) as Record<string, unknown>;
    const chargeLines = Array.isArray(bill.chargeLines)
      ? (bill.chargeLines as Array<Record<string, unknown>>)
      : [];
    const netMeter =
      bill.netMeter && typeof bill.netMeter === 'object'
        ? (bill.netMeter as Record<string, unknown>)
        : null;
    const arrears = (bill.arrears || {}) as Record<string, unknown>;
    const summaryArr = Array.isArray(bill.summary)
      ? (bill.summary as Array<Record<string, unknown>>)
      : [];
    const notes = (bill.notes || {}) as Record<string, unknown>;

    const str = (v: unknown) =>
      v !== null && v !== undefined && String(v).trim() ? String(v).trim() : undefined;

    const totalReading =
      readings.find((r) => /^total\s*consumption/i.test(String(r.label || '').trim())) ||
      readings[readings.length - 1];
    const kwhFromReadings = Math.max(0, Math.round(parseTrimmedNumber(totalReading?.kwh)));
    const kvahFromReadings = Math.max(0, Math.round(parseTrimmedNumber(totalReading?.kvah)));
    const billedKvah = Math.max(
      0,
      Math.round(parseTrimmedNumber(mainConsumption.billedKvah) || kvahFromReadings)
    );
    const unitsKwh = kwhFromReadings > 0 ? kwhFromReadings : billedKvah;

    const findSummaryAmount = (pattern: RegExp): number => {
      const hit = summaryArr.find((s) => pattern.test(String(s.label || '')));
      return hit ? roundRupee2(parseTrimmedNumber(hit.amount)) : 0;
    };

    const netBillAmt = findSummaryAmount(/net\s*bill\s*amount/i);
    const grossTotalAmt = findSummaryAmount(/gross\s*total/i);
    const totalPayableAmt = findSummaryAmount(/total\s*amount\s*payable/i);
    const totalArrearsAmt =
      findSummaryAmount(/total\s*arrears/i) || roundRupee2(parseTrimmedNumber(arrears.total));

    const billAmountInr = Math.max(0, netBillAmt || grossTotalAmt || totalPayableAmt);
    const amountPayableInr = Math.max(0, totalPayableAmt || roundRupee2(billAmountInr + totalArrearsAmt));

    const findCharge = (pattern: RegExp): number | undefined => {
      const hit = chargeLines.find((c) => pattern.test(String(c.label || '')));
      if (!hit || hit.amount === undefined || hit.amount === null) return undefined;
      return roundRupee2(parseTrimmedNumber(hit.amount));
    };

    const energyChargeInr = findCharge(/energy\s*charge/i);
    const fixedChargeInr = findCharge(/demand\s*charge|fixed\s*charge/i);
    const customerChargeInr = findCharge(/customer\s*charge/i);
    const electricityDutyInr = findCharge(/electricity\s*duty/i);

    const contractedMdKva = parseTrimmedNumber(consumer.contractedMd);
    // Approximate kW from Contracted MD (kVA * 0.9 PF) for solar sizing default
    const contractedLoadKw =
      contractedMdKva > 0 ? Math.round(contractedMdKva * 0.9 * 10) / 10 : undefined;

    const voltageKv =
      str(consumer.actualVoltage) || str(consumer.specifiedVoltage) || '11 kV';
    const feederName = str(consumer.feeder);
    const consumerName = str(consumer.name);
    const portalScno = str(consumer.scno) || cleanHtScno;
    const addressParts = [
      str(consumer.address1),
      str(consumer.address2),
      str(consumer.address3),
    ].filter(Boolean);
    const consumerAddress = addressParts.length > 0 ? addressParts.join(', ') : undefined;

    const billMonthStr = str(header.billMonth);
    const billDate = str(header.billDate);
    const dueDate = str(header.dueDate);
    const disconnectionDate = str(header.disconnectionDate);
    const acdDue = roundRupee2(parseTrimmedNumber(notes.acdDue));
    const netMeterRecordedUnits = netMeter
      ? Math.round(parseTrimmedNumber(netMeter.recordedUnits))
      : undefined;

    if (!consumerName && unitsKwh === 0 && billAmountInr === 0) {
      return {
        status: 'not_found',
        portalReachable: true,
        httpStatus: 404,
        livePortalBill: null,
        historyRows: [],
        captchaChallenge: null,
        message: `No active TGSPDCL HT bill record returned for "${cleanHtScno}". Verify your HT Service Number.`,
      };
    }

    const parsedMY = parseMonthYearToken(billMonthStr || billDate || '');
    const historyRows: ParsedPortalHistoryRow[] = [];
    if (typeof parsedMY.month0 === 'number' && typeof parsedMY.year === 'number') {
      historyRows.push({
        month0: parsedMY.month0,
        year: parsedMY.year,
        rawMonth:
          billMonthStr || `${MONTH_NAMES[parsedMY.month0]}-${String(parsedMY.year).slice(-2)}`,
        unitsKwh,
        billAmountInr,
        demandInr: billAmountInr,
        closingBalanceInr: amountPayableInr,
      });
    }

    const circleMatch = portalScno.match(/^([A-Z]{3})/);
    const livePortalBill: LivePortalBill = {
      consumerName,
      consumerAddress,
      uscno: portalScno,
      scno: portalScno,
      circleCode: circleMatch?.[1],
      billAmountInr,
      currentMonthDemandInr: billAmountInr,
      acdAmountDueInr: acdDue > 0 ? acdDue : undefined,
      amountPayableInr,
      arrearsInr: totalArrearsAmt > 0 ? totalArrearsAmt : undefined,
      unitsKwh,
      contractedLoadKw,
      phaseType: 'three_phase',
      serviceVoltageType: 'HT',
      contractedMdKva: contractedMdKva > 0 ? contractedMdKva : undefined,
      voltageKv,
      billedKvah: billedKvah > 0 ? billedKvah : undefined,
      feederName,
      netMeterRecordedUnits,
      categoryCode: 2,
      categoryDecode: str(consumer.category) || 'HT Industrial / Commercial',
      energyChargeInr,
      fixedChargeInr,
      customerChargeInr,
      electricityDutyInr,
      billDate: billDate || billMonthStr,
      dueDate,
      disconnectionDate,
      viewEbillUrl: 'https://tgsouthernpower.org/#consumer-services/bill-enquiry/ht',
      sourcePortal: 'TGSPDCL Official HT Bill API',
    };

    const mdNote = contractedMdKva > 0 ? ` · CMD ${contractedMdKva} kVA (${voltageKv})` : '';
    const kvahNote = billedKvah > 0 ? ` / ${billedKvah.toLocaleString('en-IN')} kVAh` : '';
    return {
      status: 'fetched',
      portalReachable: true,
      httpStatus: 200,
      livePortalBill,
      historyRows,
      captchaChallenge: null,
      message: `Fetched verified TGSPDCL HT bill${consumerName ? ` (${consumerName})` : ''}: ${unitsKwh.toLocaleString('en-IN')} kWh${kvahNote} · ₹${billAmountInr.toLocaleString('en-IN')}${mdNote}.`,
    };
  } catch (err) {
    const isTimeout =
      err instanceof Error &&
      (err.name === 'TimeoutError' || err.name === 'AbortError' || /timeout/i.test(err.message));
    return {
      status: 'error',
      portalReachable: false,
      httpStatus: 0,
      livePortalBill: null,
      historyRows: [],
      captchaChallenge: null,
      message: isTimeout
        ? 'TGSPDCL HT Bill Enquiry timed out. Please retry or open the official TGSPDCL HT portal.'
        : 'Could not reach TGSPDCL HT Bill Enquiry right now. Open the official HT portal or paste your bill rows below.',
    };
  }
}

async function fetchTgspdclLiveData(
  uscno: string,
  options: { captchaId?: string; captchaAnswer?: string; mobileNumber?: string }
): Promise<{
  status: 'fetched' | 'captcha_required' | 'not_found' | 'error';
  portalReachable: boolean;
  httpStatus: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  captchaChallenge: CaptchaChallenge | null;
  message: string;
}> {
  let lookupToken = '';
  let lastStatus = 200;

  // 1. Exchange CAPTCHA answer for X-Lookup-Token when provided
  if (options.captchaId && options.captchaAnswer) {
    try {
      const tokenResp = await fetch('https://tgsouthernpower.org/api/public/lookup-token', {
        method: 'POST',
        signal: AbortSignal.timeout(5000),
        headers: {
          ...BROWSER_HEADERS,
          'Content-Type': 'application/json',
          'X-API-Key': TGSPDCL_API_KEY,
          Referer: 'https://tgsouthernpower.org/',
        },
        body: JSON.stringify({
          captchaId: options.captchaId,
          answer: options.captchaAnswer.trim(),
        }),
      });
      const tokenJson = await tokenResp.json().catch(() => ({}));
      if (!tokenResp.ok || !tokenJson?.token) {
        const freshCaptcha = await generateTgspdclCaptcha();
        return {
          status: 'captcha_required',
          portalReachable: true,
          httpStatus: tokenResp.status,
          livePortalBill: null,
          historyRows: [],
          captchaChallenge: freshCaptcha,
          message:
            tokenJson?.message ||
            'Incorrect TGSPDCL CAPTCHA code. Please enter the new security code below.',
        };
      }
      lookupToken = String(tokenJson.token);
    } catch {
      const freshCaptcha = await generateTgspdclCaptcha();
      return {
        status: 'captcha_required',
        portalReachable: true,
        httpStatus: 0,
        livePortalBill: null,
        historyRows: [],
        captchaChallenge: freshCaptcha,
        message: 'TGSPDCL CAPTCHA verification timed out. Please try the new security code.',
      };
    }
  }

  const baseHeaders: Record<string, string> = {
    ...BROWSER_HEADERS,
    'X-API-Key': TGSPDCL_API_KEY,
    Referer: 'https://tgsouthernpower.org/',
    ...(lookupToken ? { 'X-Lookup-Token': lookupToken } : {}),
  };

  const historyRows: ParsedPortalHistoryRow[] = [];
  let downloadJson: Record<string, unknown> | null = null;
  let downloadStatus = 0;
  let historyReachable = false;

  // 2. Fetch official /api/public/bill/download/{uscno}, /api/public/bill/history?uscno={uscno}, and /api/public/bill-enquiry?uscno={uscno} in parallel
  const [dlResult, histResult, earlyEnqResult] = await Promise.all([
    fetch(`https://tgsouthernpower.org/api/public/bill/download/${encodeURIComponent(uscno)}`, {
      signal: AbortSignal.timeout(7000),
      headers: baseHeaders,
    }).catch(() => null),
    fetch(`https://tgsouthernpower.org/api/public/bill/history?uscno=${encodeURIComponent(uscno)}`, {
      signal: AbortSignal.timeout(7000),
      headers: baseHeaders,
    }).catch(() => null),
    lookupToken
      ? fetch(`https://tgsouthernpower.org/api/public/bill-enquiry?uscno=${encodeURIComponent(uscno)}`, {
          signal: AbortSignal.timeout(6500),
          headers: baseHeaders,
        }).catch(() => null)
      : Promise.resolve(null),
  ]);

  let earlyEnqJson: Record<string, unknown> | null = null;
  if (earlyEnqResult && earlyEnqResult.ok) {
    const rawEnq = await earlyEnqResult.json().catch(() => null);
    if (rawEnq && typeof rawEnq === 'object') {
      earlyEnqJson = rawEnq as Record<string, unknown>;
    }
  }

  if (dlResult) {
    downloadStatus = dlResult.status;
    if (dlResult.status < 500) historyReachable = true;
    const rawDl = await dlResult.json().catch(() => null);
    if (dlResult.ok && rawDl && typeof rawDl === 'object') {
      downloadJson = rawDl as Record<string, unknown>;
    }
  }

  if (histResult) {
    if (histResult.status < 500) historyReachable = true;
    const histRaw = await histResult.json().catch(() => null);
    const histArray = Array.isArray(histRaw)
      ? histRaw
      : histRaw && typeof histRaw === 'object' && Array.isArray((histRaw as Record<string, unknown>).data)
        ? ((histRaw as Record<string, unknown>).data as unknown[])
        : histRaw && typeof histRaw === 'object' && Array.isArray((histRaw as Record<string, unknown>).history)
          ? ((histRaw as Record<string, unknown>).history as unknown[])
          : [];
    if (histResult.ok && histArray.length > 0) {
      for (const rawItem of histArray) {
        if (!rawItem || typeof rawItem !== 'object') continue;
        const item = rawItem as Record<string, unknown>;
        const rawMonth = String(
          item.BILLMONTH || item.billmonth || item.MONTH || item.month || item.BILL_MONTH || ''
        ).trim();
        const parsedMY = parseMonthYearToken(rawMonth);
        const unitsKwh = Math.max(
          0,
          Math.round(
            parseTrimmedNumber(
              item.UNITS ??
                item.units ??
                item.BILLEDUNITS ??
                item.BILLED_UNITS ??
                item.KWH ??
                item.kwh ??
                0
            )
          )
        );
        const demandInr = Math.max(
          0,
          roundRupee2(
            parseTrimmedNumber(
              item.DEMAND ??
                item.demand ??
                item.CURDEMAND ??
                item.BILLAMT ??
                item.TOTAMT ??
                item.NETAMT ??
                item.AMOUNTPAYABLE ??
                item.billAmount ??
                0
            )
          )
        );
        const billAmountInr = demandInr;
        const paidRaw = item.PAID ?? item.paid;
        const paidInr = paidRaw !== undefined && paidRaw !== null ? roundRupee2(parseTrimmedNumber(paidRaw)) : undefined;
        const obalRaw = item.OBAL ?? item.obal;
        const openingBalanceInr =
          obalRaw !== undefined && obalRaw !== null ? roundRupee2(parseTrimmedNumber(obalRaw)) : undefined;
        const cbalRaw = item.CBAL ?? item.cbal;
        const closingBalanceInr =
          cbalRaw !== undefined && cbalRaw !== null ? roundRupee2(parseTrimmedNumber(cbalRaw)) : undefined;
        const adjRaw = item.ADJST ?? item.adjst;
        const adjustmentInr =
          adjRaw !== undefined && adjRaw !== null ? roundRupee2(parseTrimmedNumber(adjRaw)) : undefined;
        const prnoRaw = item.PRNO ?? item.prno;
        const receiptNo =
          prnoRaw !== undefined && prnoRaw !== null && String(prnoRaw).trim()
            ? String(prnoRaw).trim()
            : undefined;
        const paidDate = formatPortalPaidDate(item.PRDT ?? item.prdt);

        // Preserve every verified portal month including ₹0 / 0-unit Gruha Jyothi or locked-house months
        if (rawMonth || typeof parsedMY.month0 === 'number' || unitsKwh > 0 || billAmountInr > 0) {
          historyRows.push({
            month0: parsedMY.month0,
            year: parsedMY.year,
            rawMonth,
            unitsKwh,
            billAmountInr,
            demandInr,
            ...(typeof paidInr === 'number' ? { paidInr } : {}),
            ...(typeof openingBalanceInr === 'number' ? { openingBalanceInr } : {}),
            ...(typeof closingBalanceInr === 'number' ? { closingBalanceInr } : {}),
            ...(typeof adjustmentInr === 'number' ? { adjustmentInr } : {}),
            ...(receiptNo ? { receiptNo } : {}),
            ...(paidDate ? { paidDate } : {}),
          });
        }
      }
    }
  }

  const unwrap = (obj: Record<string, unknown> | null) =>
    obj && typeof obj.data === 'object' && obj.data !== null
      ? (obj.data as Record<string, unknown>)
      : obj;

  const str = (v: unknown) =>
    v !== null && v !== undefined && String(v).trim() ? String(v).trim() : undefined;

  const dlData = unwrap(downloadJson);
  const dlUnits = Math.max(
    0,
    Math.round(
      parseTrimmedNumber(
        dlData?.BLDUNITS ?? dlData?.UNITS ?? dlData?.BILLEDUNITS ?? dlData?.BILLED_UNITS ?? 0
      )
    )
  );
  const dlBillAmt = Math.max(
    0,
    roundRupee2(
      parseTrimmedNumber(
        dlData?.BILLAMT ?? dlData?.NETAMT ?? dlData?.CURDEMAND ?? dlData?.TOTALAMOUNT ?? 0
      )
    )
  );
  const dlTotalPayable = Math.max(
    0,
    roundRupee2(
      parseTrimmedNumber(
        dlData?.TOTAL_DUE ?? dlData?.TOTALAMOUNT ?? dlData?.NETAMT ?? dlBillAmt
      )
    )
  );
  const dlHasCurrentBill = Boolean(
    dlData && (dlData.CTUKSCNO || dlData.CTNAME || dlUnits > 0 || dlBillAmt > 0)
  );

  if (dlHasCurrentBill && dlData) {
    const dlBillDate = str(dlData.BLDT ?? dlData.CTPRESENTDT);
    const dlLoadKw = parseTrimmedNumber(dlData.CTLOAD);
    const dlPhaseNum = parseTrimmedNumber(dlData.CTMTRPHASE);
    const dlCatCode = dlData.CTCAT !== undefined ? parseTrimmedNumber(dlData.CTCAT) : undefined;
    const dlArr = parseTrimmedNumber(dlData.ARRAMT);
    const dlCurrArr = parseTrimmedNumber(dlData.CURRARR);
    const dlAprArr = parseTrimmedNumber(dlData.APRARR);
    const dlArrears = Math.max(0, roundRupee2(dlArr || dlCurrArr + dlAprArr));
    const dlClose = dlData.CTMTRCLRDG !== undefined ? parseTrimmedNumber(dlData.CTMTRCLRDG) : undefined;
    const dlOpen = dlData.CTMTROPNRDG !== undefined ? parseTrimmedNumber(dlData.CTMTROPNRDG) : undefined;
    const dlDays = dlData.NOOFDAYS !== undefined ? parseTrimmedNumber(dlData.NOOFDAYS) : undefined;
    const portalUscno = str(dlData.CTUKSCNO ?? dlData.UKSCNO) || uscno;

    const round2 = (n: number) => Number(n.toFixed(2));
    const energyChargeInr =
      dlData.BTENGCHG !== undefined ? round2(parseTrimmedNumber(dlData.BTENGCHG)) : undefined;
    const fixedChargeInr =
      dlData.BTFIXCHG !== undefined ? round2(parseTrimmedNumber(dlData.BTFIXCHG)) : undefined;
    const customerChargeInr =
      dlData.BTCUSTCHG !== undefined ? round2(parseTrimmedNumber(dlData.BTCUSTCHG)) : undefined;
    const electricityDutyInr =
      dlData.BTELDTY !== undefined ? round2(parseTrimmedNumber(dlData.BTELDTY)) : undefined;
    const trueUpChargeInr =
      dlData.TRUEUP_AMOUNT !== undefined ? round2(parseTrimmedNumber(dlData.TRUEUP_AMOUNT)) : undefined;
    const lossGainInr =
      dlData.LOSS_GAIN !== undefined ? round2(parseTrimmedNumber(dlData.LOSS_GAIN)) : undefined;
    const adjAmtInr =
      dlData.ADJAMT !== undefined ? round2(parseTrimmedNumber(dlData.ADJAMT)) : undefined;

    // Merge the newest current bill cycle from /bill/download into historyRows
    const dlMY = dlBillDate ? parseMonthYearToken(dlBillDate) : {};
    const mergedHistoryInput = [...historyRows];
    if (typeof dlMY.month0 === 'number' && typeof dlMY.year === 'number' && (dlUnits > 0 || dlBillAmt > 0)) {
      mergedHistoryInput.push({
        month0: dlMY.month0,
        year: dlMY.year,
        rawMonth: `${MONTH_NAMES[dlMY.month0]}-${String(dlMY.year).slice(-2)}`,
        unitsKwh: dlUnits,
        billAmountInr: dlBillAmt,
        demandInr: dlBillAmt,
        ...(typeof adjAmtInr === 'number' ? { adjustmentInr: adjAmtInr } : {}),
      });
    }
    const chronological = dedupeAndMergeHistoryRows(mergedHistoryInput);

    const earlyEnq = unwrap(earlyEnqJson);
    const livePortalBill: LivePortalBill = {
      consumerName: str(dlData.CTNAME ?? dlData.CUSTOMERNAME ?? earlyEnq?.consName),
      consumerAddress: str(dlData.ADDRESS ?? dlData.CUSTOMERADD),
      uscno: portalUscno,
      scno: str(dlData.SCNO ?? dlData.CTSCNO),
      billNo: str(dlData.BLNO ?? dlData.BILLNO),
      unitsKwh: dlUnits,
      billAmountInr: dlBillAmt,
      currentMonthDemandInr: dlBillAmt,
      amountPayableInr: dlTotalPayable,
      arrearsInr: dlArrears,
      paidAmountInr:
        earlyEnq?.paidAmount !== undefined ? roundRupee2(parseTrimmedNumber(earlyEnq.paidAmount)) : undefined,
      contractedLoadKw: dlLoadKw > 0 ? dlLoadKw : undefined,
      phaseType: dlPhaseNum === 3 ? 'three_phase' : dlPhaseNum === 1 ? 'single_phase' : undefined,
      categoryCode: dlCatCode,
      categoryDecode: str(dlData.CAT_DECODE),
      meterNumber: str(dlData.CTMTRNO),
      eroName: str(dlData.ERONAME),
      sectionName: str(dlData.CTSECNAME),
      meterPresentReading: dlClose,
      meterPrevReading: dlOpen,
      billingDays: dlDays,
      energyChargeInr,
      fixedChargeInr,
      customerChargeInr,
      electricityDutyInr,
      trueUpChargeInr,
      trueUpFinYear: str(dlData.TRUEUP_FINYEAR),
      lossGainInr,
      adjustmentInr: adjAmtInr,
      fromDate: str(dlData.CTPREVDT),
      toDate: str(dlData.CTPRESENTDT),
      billDate: dlBillDate || str(earlyEnq?.billDate),
      dueDate: str(dlData.DUEDT ?? earlyEnq?.dueDate),
      disconnectionDate: str(dlData.DISCDT),
      paidDate: str(dlData.LASTPAIDDT ?? earlyEnq?.paidDate),
      viewEbillUrl: 'https://webportal.tgsouthernpower.org/ConsumerInfo/',
      sourcePortal: 'TGSPDCL Official API',
    };

    const nameNote = livePortalBill.consumerName ? ` (${livePortalBill.consumerName})` : '';
    const loadNote = livePortalBill.contractedLoadKw ? ` · ${livePortalBill.contractedLoadKw} kW` : '';
    return {
      status: 'fetched',
      portalReachable: true,
      httpStatus: 200,
      livePortalBill,
      historyRows: chronological,
      captchaChallenge: null,
      message:
        chronological.length >= 2
          ? `Fetched ${chronological.length} verified billing months + live bill${nameNote}: ${dlUnits} kWh · ₹${dlBillAmt.toLocaleString('en-IN')}${loadNote} directly from TGSPDCL.`
          : `Fetched verified TGSPDCL bill${nameNote}: ${dlUnits} kWh · ₹${dlBillAmt.toLocaleString('en-IN')}${loadNote}.`,
    };
  }

  // 3. Fallback to /api/public/bill & /api/public/bill-enquiry when /download did not return bill details
  let billJson: Record<string, unknown> | null = null;
  let enquiryJson: Record<string, unknown> | null = null;
  let billRespStatus = downloadStatus;
  const activeQs = `uscno=${encodeURIComponent(uscno)}`;

  try {
    const billResp = await fetch(`https://tgsouthernpower.org/api/public/bill?${activeQs}`, {
      signal: AbortSignal.timeout(6000),
      headers: baseHeaders,
    });
    billRespStatus = billResp.status;
    lastStatus = billResp.status;
    billJson = (await billResp.json().catch(() => null)) as Record<string, unknown> | null;

    if (billRespStatus === 428) {
      // Request official TGSPDCL CAPTCHA + quick Easebuzz existence peek in parallel.
      // CRITICAL: Always present the official TGSPDCL CAPTCHA so the user gets exact 12-month metered
      // billing history + exact charge breakup from tgsouthernpower.org instead of a 1-month estimate!
      const [freshCaptcha, ebTg] = await Promise.all([
        generateTgspdclCaptcha(),
        fetchTgspdclViaEasebuzz(uscno),
      ]);

      if (ebTg && ebTg.status === 'not_found' && historyRows.length === 0) {
        return ebTg;
      }

      if (historyRows.length >= 2) {
        const chronological = dedupeAndMergeHistoryRows(historyRows);
        const latestHist = chronological[chronological.length - 1];
        const ebBill = ebTg?.status === 'fetched' ? ebTg.livePortalBill : null;
        return {
          status: 'fetched',
          portalReachable: true,
          httpStatus: 200,
          livePortalBill: {
            ...(ebBill || {}),
            uscno,
            unitsKwh: latestHist.unitsKwh > 0 ? latestHist.unitsKwh : ebBill?.unitsKwh || 0,
            billAmountInr: latestHist.billAmountInr > 0 ? latestHist.billAmountInr : ebBill?.billAmountInr || 0,
            billDate: ebBill?.billDate || latestHist.rawMonth,
            viewEbillUrl: 'https://webportal.tgsouthernpower.org/ConsumerInfo/',
            sourcePortal: ebBill
              ? 'TGSPDCL Official API + Pay Gateway'
              : 'TGSPDCL Official API',
            isFromHistoryFallback: !ebBill,
          },
          historyRows: chronological,
          captchaChallenge: null,
          message: `Fetched ${chronological.length} billing months${ebBill?.consumerName ? ` for ${ebBill.consumerName}` : ''} directly from TGSPDCL (${chronological[0].rawMonth || 'Start'} → ${latestHist.rawMonth || 'Latest'}).`,
        };
      }

      if (freshCaptcha) {
        const foundName = ebTg?.status === 'fetched' ? ebTg.livePortalBill?.consumerName : undefined;
        return {
          status: 'captcha_required',
          portalReachable: true,
          httpStatus: 428,
          livePortalBill: null,
          historyRows: [],
          captchaChallenge: freshCaptcha,
          message: foundName
            ? `TGSPDCL consumer found (${foundName}). Enter the security code above to fetch exact 12-month metered bill history & full bill details.`
            : 'TGSPDCL requires entering the official security code above to fetch exact 12-month metered bill history & full bill details.',
        };
      }

      // Only fall back to 1-month Easebuzz gateway when TGSPDCL CAPTCHA service itself is unreachable
      if (ebTg && ebTg.status === 'fetched') {
        return ebTg;
      }

      return {
        status: 'captcha_required',
        portalReachable: true,
        httpStatus: 428,
        livePortalBill: null,
        historyRows: [],
        captchaChallenge: null,
        message:
          'TGSPDCL requires solving the official security CAPTCHA for this USC Number.',
      };
    }

    if (lookupToken) {
      const enqResp = await fetch(
        `https://tgsouthernpower.org/api/public/bill-enquiry?${activeQs}`,
        {
          signal: AbortSignal.timeout(5500),
          headers: baseHeaders,
        }
      ).catch(() => null);
      if (enqResp && enqResp.ok) {
        enquiryJson = (await enqResp.json().catch(() => null)) as Record<string, unknown> | null;
      }
    }
  } catch {
    if (historyRows.length > 0) {
      const chronological = dedupeAndMergeHistoryRows(historyRows);
      const latestHist = chronological[chronological.length - 1];
      return {
        status: 'fetched',
        portalReachable: true,
        httpStatus: 200,
        livePortalBill: {
          uscno,
          unitsKwh: latestHist.unitsKwh,
          billAmountInr: latestHist.billAmountInr,
          billDate: latestHist.rawMonth,
          viewEbillUrl: 'https://webportal.tgsouthernpower.org/ConsumerInfo/',
          sourcePortal: 'TGSPDCL Official API',
          isFromHistoryFallback: true,
        },
        historyRows: chronological,
        captchaChallenge: null,
        message: `Fetched ${chronological.length} exact billing months directly from TGSPDCL.`,
      };
    }
    // 3b. Official TGSPDCL Online Bill Pay Gateway fallback whenever primary web API fails without history
    if (historyRows.length === 0) {
      const ebTg = await fetchTgspdclViaEasebuzz(uscno);
      if (ebTg) return ebTg;
    }

    return {
      status: 'error',
      portalReachable: historyReachable,
      httpStatus: lastStatus,
      livePortalBill: null,
      historyRows: [],
      captchaChallenge: null,
      message: 'Could not reach TGSPDCL live bill API right now. Please try again or use Portal Paste.',
    };
  }

  const bData = unwrap(billJson);
  const eData = unwrap(enquiryJson);

  const isExplicitNotFound =
    (billJson && billJson.success === false && (!bData || Object.keys(bData).length === 0)) ||
    (billRespStatus === 404 && !eData && historyRows.length === 0);

  if (isExplicitNotFound && !eData && historyRows.length === 0) {
    const serverMsg = String(
      billJson?.message || 'Consumer not found on TGSPDCL. Please verify your USC Number.'
    );
    return {
      status: 'not_found',
      portalReachable: true,
      httpStatus: billRespStatus || 404,
      livePortalBill: null,
      historyRows: [],
      captchaChallenge: null,
      message: serverMsg,
    };
  }

  const unitsKwh = Math.max(
    0,
    Math.round(
      parseTrimmedNumber(
        bData?.UNITS ??
          bData?.BILLEDUNITS ??
          bData?.BILLED_UNITS ??
          bData?.KWH ??
          bData?.units ??
          eData?.units ??
          eData?.billedUnits ??
          0
      )
    )
  );
  const billAmountInr = Math.max(
    0,
    roundRupee2(
      parseTrimmedNumber(
        bData?.BILLAMT ??
          bData?.CURDEMAND ??
          bData?.DEMAND ??
          eData?.billAmount ??
          bData?.TOTAMT ??
          bData?.NETAMT ??
          bData?.AMOUNTPAYABLE ??
          0
      )
    )
  );
  const amountPayableInr = Math.max(
    0,
    roundRupee2(parseTrimmedNumber(bData?.AMOUNTPAYABLE ?? bData?.TOTAMT ?? bData?.NETAMT ?? billAmountInr))
  );

  if (unitsKwh === 0 && billAmountInr === 0 && historyRows.length === 0) {
    const ebTg = await fetchTgspdclViaEasebuzz(uscno);
    if (ebTg && ebTg.status === 'fetched') {
      return ebTg;
    }
    return {
      status: 'not_found',
      portalReachable: true,
      httpStatus: billRespStatus || 200,
      livePortalBill: null,
      historyRows: [],
      captchaChallenge: null,
      message: String(
        billJson?.message ||
          'No active bill/units found on TGSPDCL for this USC Number.'
      ),
    };
  }

  const portalUscno = str(bData?.UKSCNO) || uscno;
  const bLoad = parseTrimmedNumber(bData?.LOAD ?? bData?.CTLOAD);
  const billDateStr = str(bData?.BILLDATE ?? eData?.billDate);
  const bMY = billDateStr ? parseMonthYearToken(billDateStr) : {};
  const merged = [...historyRows];
  if (typeof bMY.month0 === 'number' && typeof bMY.year === 'number' && (unitsKwh > 0 || billAmountInr > 0)) {
    merged.push({
      month0: bMY.month0,
      year: bMY.year,
      rawMonth: `${MONTH_NAMES[bMY.month0]}-${String(bMY.year).slice(-2)}`,
      unitsKwh,
      billAmountInr,
      demandInr: billAmountInr,
    });
  }
  const chronological = dedupeAndMergeHistoryRows(merged);

  const livePortalBill: LivePortalBill = {
    consumerName: str(bData?.CUSTOMERNAME ?? eData?.consName),
    consumerAddress: str(bData?.CUSTOMERADD),
    uscno: portalUscno,
    unitsKwh,
    billAmountInr,
    currentMonthDemandInr: billAmountInr,
    amountPayableInr,
    arrearsInr: roundRupee2(parseTrimmedNumber(bData?.ARRAMT ?? eData?.totalArrears ?? 0)),
    paidAmountInr: roundRupee2(parseTrimmedNumber(eData?.paidAmount ?? 0)),
    contractedLoadKw: bLoad > 0 ? bLoad : undefined,
    billDate: billDateStr,
    dueDate: str(bData?.DUEDATE ?? eData?.dueDate),
    paidDate: str(eData?.paidDate),
    viewEbillUrl: 'https://webportal.tgsouthernpower.org/ConsumerInfo/',
    sourcePortal: 'TGSPDCL Official API',
  };

  return {
    status: 'fetched',
    portalReachable: true,
    httpStatus: 200,
    livePortalBill,
    historyRows: chronological,
    captchaChallenge: null,
    message:
      chronological.length >= 2
        ? `Fetched ${chronological.length} billing months + live current bill (${unitsKwh} kWh · ₹${billAmountInr}) directly from TGSPDCL.`
        : `Fetched live bill directly from TGSPDCL${livePortalBill.consumerName ? ` for ${livePortalBill.consumerName}` : ''}: ${unitsKwh} kWh · ₹${billAmountInr}.`,
  };
}

async function fetchTgspdclViaEasebuzz(uscno: string): Promise<{
  status: 'fetched' | 'not_found';
  portalReachable: boolean;
  httpStatus: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  captchaChallenge: CaptchaChallenge | null;
  message: string;
} | null> {
  try {
    const resp = await fetch('https://layer.easebuzz.in/tgspdcl/api/v1/fetchbilldetails/', {
      method: 'POST',
      signal: AbortSignal.timeout(6000),
      headers: {
        ...BROWSER_HEADERS,
        'Content-Type': 'application/json',
        Origin: 'https://vas.easebuzz.in',
        Referer: 'https://vas.easebuzz.in/TGSPDCL/Billpay',
      },
      body: JSON.stringify({ service_number: uscno, service_type: 'N' }),
    });
    if (!resp.ok) return null;
    const json = (await resp.json().catch(() => null)) as {
      success?: boolean;
      message?: string;
      data?: Record<string, unknown>;
    } | null;
    if (!json) return null;
    if (!json.success || !json.data) {
      if (/does not exist|invalid/i.test(json.message || '')) {
        return {
          status: 'not_found',
          portalReachable: true,
          httpStatus: 200,
          livePortalBill: null,
          historyRows: [],
          captchaChallenge: null,
          message: `No TGSPDCL consumer found for USC Number "${uscno}". Verify your 9-digit TGSPDCL USC Number.`,
        };
      }
      return null;
    }

    const d = json.data;
    const str = (v: unknown) =>
      v !== null && v !== undefined && String(v).trim() ? String(v).trim() : undefined;
    const totalAmt = Math.max(0, roundRupee2(parseTrimmedNumber(d.totalAmount ?? d.amountPayable)));
    const billDate = str(d.billDate);
    const dueDate = str(d.dueDate);
    const consumerName = str(d.customerName);
    const scno = str(d.serviceNo);
    const eroCode = str(d.eroCode);
    const unitsKwh = totalAmt > 0 ? estimateServerUnitsFromBill(totalAmt, 'telangana', 'domestic', 3) : 0;
    const my = billDate ? parseMonthYearToken(billDate) : {};
    const historyRows: ParsedPortalHistoryRow[] =
      typeof my.month0 === 'number' && typeof my.year === 'number'
        ? [
            {
              month0: my.month0,
              year: my.year,
              rawMonth: `${MONTH_NAMES[my.month0]}-${String(my.year).slice(-2)}`,
              unitsKwh,
              billAmountInr: totalAmt,
              demandInr: totalAmt,
            },
          ]
        : [];

    return {
      status: 'fetched',
      portalReachable: true,
      httpStatus: 200,
      livePortalBill: {
        consumerName,
        uscno,
        scno,
        eroName: eroCode ? `ERO ${eroCode}` : undefined,
        billNo: str(d.txnId),
        billAmountInr: totalAmt,
        currentMonthDemandInr: totalAmt,
        amountPayableInr: Math.max(0, roundRupee2(parseTrimmedNumber(d.amountPayable ?? totalAmt))),
        unitsKwh,
        unitsEstimatedFromDemand: unitsKwh > 0,
        billDate,
        dueDate,
        viewEbillUrl: 'https://vas.easebuzz.in/TGSPDCL/Billpay',
        sourcePortal: 'TGSPDCL Official Pay Gateway',
      },
      historyRows,
      captchaChallenge: null,
      message: `Fetched live TGSPDCL bill${consumerName ? ` for ${consumerName}` : ''} (${unitsKwh > 0 ? `${unitsKwh} kWh TGERC est. · ` : ''}₹${totalAmt.toLocaleString('en-IN')}${billDate ? `, ${billDate}` : ''}) via official TGSPDCL payment gateway.`,
    };
  } catch {
    return null;
  }
}

function decodeTgnpdclCategory(rawCat: unknown): { code?: number; label?: string; calcCategory: 'domestic' | 'commercial' } {
  const num = Math.round(parseTrimmedNumber(rawCat));
  if (num === 1) return { code: 1, label: 'LT-I Domestic', calcCategory: 'domestic' };
  if (num === 2) return { code: 2, label: 'LT-II Commercial', calcCategory: 'commercial' };
  if (num === 3) return { code: 3, label: 'LT-III Industrial', calcCategory: 'commercial' };
  if (num === 4) return { code: 4, label: 'LT-IV Cottage Ind.', calcCategory: 'domestic' };
  if (num === 5) return { code: 5, label: 'LT-V Agriculture', calcCategory: 'domestic' };
  if (num === 6) return { code: 6, label: 'LT-VI Streetlight / PWS', calcCategory: 'commercial' };
  if (num === 7) return { code: 7, label: 'LT-VII General Purpose', calcCategory: 'commercial' };
  return { label: rawCat ? `Cat-${String(rawCat).trim()}` : undefined, calcCategory: 'domestic' };
}

async function fetchTgnpdclLiveData(
  uscno: string,
  serviceVoltageType: 'LT' | 'HT' = 'LT'
): Promise<{
  status: 'fetched' | 'not_found' | 'error';
  portalReachable: boolean;
  httpStatus: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  message: string;
}> {
  const cleanUsc = uscno.replace(/[\s\-_/.]/g, '').trim();
  const isHt = serviceVoltageType === 'HT';
  const directHistoryUrl = isHt
    ? `https://services.tgnpdcl.com/EBS/`
    : `http://210.212.223.83:9000/EBS/Consumer%20Management/OnlinePayCheck.jsp?uscno=${encodeURIComponent(cleanUsc)}`;

  type DirectParsedResult = ReturnType<typeof parsePortalHtmlTablesAndFields> | null;
  let directEbsStatus = 0;
  let directParsed: DirectParsedResult = null;
  let directProbed = false;

  const probeDirectEbs = async (
    timeoutMs: number
  ): Promise<{ status: number; parsed: DirectParsedResult }> => {
    directProbed = true;
    const resp = await fetch(directHistoryUrl, {
      method: 'GET',
      signal: AbortSignal.timeout(timeoutMs),
      headers: {
        ...BROWSER_HEADERS,
        Referer: 'https://tgnpdcl.com/Menu/OnlinePayBIll',
      },
    }).catch(() => null);
    let parsed: DirectParsedResult = null;
    if (resp && resp.ok) {
      const html = await resp.text().catch(() => '');
      if (html && !/Invalid|No Record/i.test(html)) {
        parsed = parsePortalHtmlTablesAndFields(html);
      }
    }
    return { status: resp?.status || 0, parsed };
  };

  // Query authorized TGNPDCL online bill-pay gateway AND Direct TGNPDCL EBS in parallel
  // so Indian networks get exact metered units & history tables without slowing down global cloud runs.
  const [easebuzzResp, parallelEbsHit] = await Promise.all([
    fetch('https://layer.easebuzz.in/tgnpdcl/api/v1/fetchbilldetails/', {
      method: 'POST',
      signal: AbortSignal.timeout(6500),
      headers: {
        ...BROWSER_HEADERS,
        'Content-Type': 'application/json',
        Origin: 'https://vas.easebuzz.in',
        Referer: 'https://vas.easebuzz.in/TGNPDCL/Billpay',
      },
      body: JSON.stringify(
        isHt ? { service_number: cleanUsc, service_type: 'H' } : { service_number: cleanUsc }
      ),
    }).catch(() => null),
    probeDirectEbs(4000),
  ]);
  directEbsStatus = parallelEbsHit.status;
  directParsed = parallelEbsHit.parsed;

  const str = (v: unknown) =>
    v !== null && v !== undefined && String(v).trim() ? String(v).trim() : undefined;

  if (easebuzzResp && easebuzzResp.ok) {
    const json = (await easebuzzResp.json().catch(() => null)) as {
      success?: boolean;
      message?: string;
      data?: Record<string, unknown>;
    } | null;

    if (json && json.success === false) {
      if (isHt) {
        return {
          status: 'error',
          portalReachable: true,
          httpStatus: 200,
          livePortalBill: null,
          historyRows: [],
          message: `TGNPDCL HT billing (${cleanUsc}) requires consumer login on TGNPDCL EBS Portal. Open the TGNPDCL HT Portal link below or paste your bill rows.`,
        };
      }
      if (cleanUsc.length !== 8) {
        return {
          status: 'not_found',
          portalReachable: true,
          httpStatus: 200,
          livePortalBill: null,
          historyRows: [],
          message: `TGNPDCL requires an 8-digit Unique Service Number (USCNO). "${cleanUsc}" has ${cleanUsc.length} characters (note: 9-digit Telangana USC numbers belong to TGSPDCL).`,
        };
      }
      return {
        status: 'not_found',
        portalReachable: true,
        httpStatus: 200,
        livePortalBill: null,
        historyRows: [],
        message: `No active consumer found on TGNPDCL for USCNO "${cleanUsc}" (${json.message || 'Invalid UNSCNO'}). Please verify the 8-digit USCNO printed on your TGNPDCL electricity bill.`,
      };
    }

    if (json && json.success && json.data) {
      const d = json.data;
      const respUsc = str(d.uscno) || cleanUsc;
      const scno = str(d.scno);
      const consumerName = str(d.name) || directParsed?.consumerName;
      const circleCode = str(d.circleCode);
      const eroName = str(d.eroName);
      const sectionName = str(d.secname);
      const areaName = str(d.area);
      const catInfo = decodeTgnpdclCategory(d.customerCatetogy ?? d.customerCategory);

      const billDate = str(d.billDate) || directParsed?.billDate;
      const dueDate = str(d.billDueDate) || directParsed?.dueDate;
      const disconnectionDate = str(d.billDisconnectionDate);
      const currentMonthDemand = Math.max(0, roundRupee2(parseTrimmedNumber(d.currentMonthDemand)));
      const arrearAmount = Math.max(0, roundRupee2(parseTrimmedNumber(d.arrearAmount)));
      const acdAmountDue = Math.max(0, roundRupee2(parseTrimmedNumber(d.acdAmountDue)));
      const billTotalAmount = Math.max(0, roundRupee2(parseTrimmedNumber(d.billTotalAmount)));
      const paymentDone = str(d.paymentDone);
      const billId = str(d.billId || d.txnId);

      // Prefer exact metered kWh from direct EBS HTML if available; otherwise compute exact TGERC slab units from live Current Month Demand ₹
      const defaultLoadKw = catInfo.calcCategory === 'commercial' ? 5 : 2;
      const hasDirectUnits = Boolean(directParsed && directParsed.unitsKwh > 0);
      const derivedUnits =
        !hasDirectUnits && currentMonthDemand > 0
          ? estimateServerUnitsFromBill(currentMonthDemand, 'telangana', catInfo.calcCategory, defaultLoadKw)
          : 0;
      const unitsKwh = hasDirectUnits ? directParsed!.unitsKwh : derivedUnits;
      const unitsEstimatedFromDemand = !hasDirectUnits && currentMonthDemand > 0 && derivedUnits > 0;

      const billAmountInr = currentMonthDemand > 0 ? currentMonthDemand : billTotalAmount;
      const amountPayableInr =
        billTotalAmount > 0
          ? billTotalAmount
          : roundRupee2(currentMonthDemand + arrearAmount + acdAmountDue);

      const mergedHistory: ParsedPortalHistoryRow[] = directParsed?.historyRows
        ? [...directParsed.historyRows]
        : [];
      const bMY = billDate ? parseMonthYearToken(billDate) : {};
      if (typeof bMY.month0 === 'number' && typeof bMY.year === 'number') {
        mergedHistory.push({
          month0: bMY.month0,
          year: bMY.year,
          rawMonth: `${MONTH_NAMES[bMY.month0]}-${String(bMY.year).slice(-2)}`,
          unitsKwh,
          billAmountInr,
          demandInr: currentMonthDemand,
          ...(arrearAmount > 0 ? { openingBalanceInr: arrearAmount } : {}),
          closingBalanceInr: amountPayableInr,
          ...(paymentDone === 'Y' && billDate ? { paidDate: billDate } : {}),
        });
      }
      const chronological = dedupeAndMergeHistoryRows(mergedHistory);

      const addressParts = [areaName, sectionName, circleCode].filter(Boolean);
      const livePortalBill: LivePortalBill = {
        consumerName,
        consumerAddress: addressParts.length > 0 ? addressParts.join(', ') : undefined,
        uscno: respUsc,
        scno,
        circleCode,
        areaName,
        billNo: billId,
        billAmountInr,
        currentMonthDemandInr: currentMonthDemand,
        acdAmountDueInr: acdAmountDue > 0 ? acdAmountDue : undefined,
        amountPayableInr,
        arrearsInr: arrearAmount,
        unitsKwh,
        unitsEstimatedFromDemand,
        categoryCode: catInfo.code,
        categoryDecode: catInfo.label,
        eroName,
        sectionName,
        billDate,
        dueDate,
        disconnectionDate,
        paidDate: paymentDone === 'Y' ? billDate : undefined,
        viewEbillUrl: 'https://vas.easebuzz.in/TGNPDCL/Billpay',
        sourcePortal: hasDirectUnits
          ? 'TGNPDCL EBS Portal & Pay Gateway'
          : 'TGNPDCL Official Pay Gateway',
      };

      const demandText =
        currentMonthDemand > 0
          ? `${unitsKwh} kWh${unitsEstimatedFromDemand ? ' (TGERC slab-matched)' : ''} · ₹${currentMonthDemand.toLocaleString('en-IN')} current demand`
          : arrearAmount > 0
          ? `₹0 current demand · ₹${arrearAmount.toLocaleString('en-IN')} arrears due`
          : `₹0 due (${paymentDone === 'Y' ? 'Paid' : 'Zero Demand / Subsidy'})`;

      return {
        status: 'fetched',
        portalReachable: true,
        httpStatus: 200,
        livePortalBill,
        historyRows: chronological,
        message: `Fetched live TGNPDCL account${consumerName ? ` (${consumerName})` : ''}${scno ? ` · SC ${scno}` : ''}: ${demandText}${billDate ? ` (Bill ${billDate})` : ''}.`,
      };
    }
  }

  // Direct TGNPDCL EBS fallback if Easebuzz did not return a valid account
  if (!directProbed) {
    const ebsHit = await probeDirectEbs(3200);
    directEbsStatus = ebsHit.status;
    directParsed = ebsHit.parsed;
  }
  if (directParsed && (directParsed.unitsKwh > 0 || directParsed.billAmountInr > 0 || directParsed.historyRows.length > 0)) {
    const livePortalBill: LivePortalBill = {
      consumerName: directParsed.consumerName,
      uscno: cleanUsc,
      billAmountInr: directParsed.billAmountInr,
      unitsKwh: directParsed.unitsKwh,
      billDate: directParsed.billDate,
      dueDate: directParsed.dueDate,
      viewEbillUrl: 'https://tgnpdcl.com/Menu/OnlinePayBIll',
      sourcePortal: 'TGNPDCL Direct EBS Portal',
    };
    return {
      status: 'fetched',
      portalReachable: true,
      httpStatus: 200,
      livePortalBill,
      historyRows: dedupeAndMergeHistoryRows(directParsed.historyRows),
      message: `Fetched live TGNPDCL bill (${directParsed.unitsKwh} kWh · ₹${directParsed.billAmountInr}) directly from TGNPDCL EBS.`,
    };
  }

  return {
    status: 'error',
    portalReachable: Boolean(easebuzzResp && easebuzzResp.status < 500),
    httpStatus: easebuzzResp?.status || directEbsStatus || 0,
    livePortalBill: null,
    historyRows: [],
    message:
      'Could not reach TGNPDCL live bill gateway right now. Open TGNPDCL Online Bill Pay / EBS History directly or paste your portal rows below.',
  };
}

function parsePortalHtmlTablesAndFields(html: string): {
  consumerName?: string;
  unitsKwh: number;
  billAmountInr: number;
  billDate?: string;
  dueDate?: string;
  historyRows: ParsedPortalHistoryRow[];
} {
  const plainText = stripTags(html);

  const matchField = (rx: RegExp): string | undefined => {
    const m = plainText.match(rx);
    return m && m[1] ? m[1].trim() : undefined;
  };

  const consumerName = matchField(
    /(?:Consumer\s*Name|Name\s*of\s*Consumer|Customer\s*Name)\s*[:\-]?\s*([A-Za-z][A-Za-z\s.]{2,45})(?=\s+(?:SCNO|UKSCNO|Service|Category|Address|Bill|Mobile|$))/i
  );

  const unitsMatch = plainText.match(
    /(?:Billed\s*Units|Consumption\s*Units|Units\s*Consumed|Total\s*Units|KWH\s*Units|Units)\s*[:\-]?\s*([\d,]+(?:\.\d+)?)/i
  );
  let unitsKwh = unitsMatch ? Math.round(parseFloat(unitsMatch[1].replace(/,/g, ''))) : 0;

  // Fallback: closing reading - opening reading if explicitly shown
  if (unitsKwh === 0) {
    const openM = plainText.match(/(?:Opening|Previous|Prev)\s*(?:Reading|KWH)\s*[:\-]?\s*([\d,]+)/i);
    const closeM = plainText.match(/(?:Closing|Current|Present)\s*(?:Reading|KWH)\s*[:\-]?\s*([\d,]+)/i);
    if (openM && closeM) {
      const diff =
        parseInt(closeM[1].replace(/,/g, ''), 10) - parseInt(openM[1].replace(/,/g, ''), 10);
      if (diff > 0 && diff < 100000) unitsKwh = diff;
    }
  }

  const billAmtMatch = plainText.match(
    /(?:Total\s*Bill\s*Amount|Net\s*Payable|Bill\s*Amount|Total\s*Amount\s*Due|Amount\s*Payable|Current\s*Bill)\s*[:\-]?\s*(?:Rs\.?|₹|INR)?\s*([\d,]+(?:\.\d+)?)/i
  );
  const billAmountInr = billAmtMatch
    ? Math.round(parseFloat(billAmtMatch[1].replace(/,/g, '')))
    : 0;

  const billDate = matchField(/(?:Bill\s*Date|Billing\s*Date)\s*[:\-]?\s*(\d{2}[-/][A-Za-z0-9]{2,3}[-/]\d{2,4})/i);
  const dueDate = matchField(/(?:Due\s*Date)\s*[:\-]?\s*(\d{2}[-/][A-Za-z0-9]{2,3}[-/]\d{2,4})/i);

  const historyRows: ParsedPortalHistoryRow[] = [];
  const parseCellNumber = (cellText: string): number => {
    const cleaned = cellText.replace(/(\d),(\d)/g, '$1$2');
    const m = cleaned.match(/\d+(?:\.\d+)?/);
    return m ? parseFloat(m[0]) : NaN;
  };

  let monthCol = -1;
  let unitsCol = -1;
  let billCol = -1;
  let openRdgCol = -1;
  let closeRdgCol = -1;

  const rowMatches = html.matchAll(/<tr[^>]*>([\s\S]*?)<\/tr>/gi);
  for (const rMatch of rowMatches) {
    const hasTh = /<th\b/i.test(rMatch[1]);
    const cells = [...rMatch[1].matchAll(/<t[dh][^>]*>([\s\S]*?)<\/t[dh]>/gi)].map((c) =>
      stripTags(c[1])
    );
    if (cells.length < 2) continue;

    // Detect table header columns dynamically to avoid mistaking S.No or meter readings for Units
    const looksLikeHeader =
      hasTh ||
      cells.some((c) => /\b(units|kwh|billed|demand|bill\s*amt|amount\s*due|payable)\b/i.test(c));

    if (looksLikeHeader) {
      const nextMonth = cells.findIndex((c) =>
        /\b(month|period|bill\s*date|cycle)\b/i.test(c)
      );
      const nextUnits = cells.findIndex(
        (c) =>
          /\b(billed\s*units|units|kwh|consumption)\b/i.test(c) &&
          !/\b(open|close|prev|pres|initial|final|reading)\b/i.test(c)
      );
      const nextBill = cells.findIndex(
        (c) =>
          /\b(bill\s*amt|bill\s*amount|demand|total\s*amt|net\s*amt|payable|amount)\b/i.test(c) &&
          !/\b(date|no|units|kwh)\b/i.test(c)
      );
      const nextOpen = cells.findIndex((c) =>
        /\b(open|prev|previous|initial).*(reading|kwh|rdg)?\b/i.test(c)
      );
      const nextClose = cells.findIndex((c) =>
        /\b(close|closing|pres|present|current|final).*(reading|kwh|rdg)?\b/i.test(c)
      );

      if (nextUnits >= 0 || nextBill >= 0) {
        monthCol = nextMonth;
        unitsCol = nextUnits;
        billCol = nextBill;
        openRdgCol = nextOpen;
        closeRdgCol = nextClose;
        continue;
      }
    }

    const monthCell =
      monthCol >= 0 && cells[monthCol]
        ? cells[monthCol]
        : cells.find((c) => typeof parseMonthYearToken(c).month0 === 'number');
    if (!monthCell) continue;
    const parsedMY = parseMonthYearToken(monthCell);
    if (typeof parsedMY.month0 !== 'number') continue;

    let rowUnits = 0;
    let rowAmt = 0;

    if (unitsCol >= 0 && billCol >= 0 && cells[unitsCol] !== undefined && cells[billCol] !== undefined) {
      const uVal = parseCellNumber(cells[unitsCol]);
      const bVal = parseCellNumber(cells[billCol]);
      rowUnits = Number.isFinite(uVal) ? Math.max(0, Math.round(uVal)) : 0;
      rowAmt = Number.isFinite(bVal) ? Math.max(0, Math.round(bVal)) : 0;
    } else if (openRdgCol >= 0 && closeRdgCol >= 0 && billCol >= 0) {
      const openVal = parseCellNumber(cells[openRdgCol] || '');
      const closeVal = parseCellNumber(cells[closeRdgCol] || '');
      const bVal = parseCellNumber(cells[billCol] || '');
      if (Number.isFinite(openVal) && Number.isFinite(closeVal) && closeVal >= openVal) {
        rowUnits = Math.round(closeVal - openVal);
      }
      rowAmt = Number.isFinite(bVal) ? Math.max(0, Math.round(bVal)) : 0;
    } else {
      // Fallback without explicit <th> headers: filter out dates, S.No (1..24), and meter readings
      const numericCells = cells
        .filter((c) => c !== monthCell && !/^\d{1,2}[-/]\d{1,2}[-/]\d{2,4}$/.test(c.trim()))
        .map((c) => ({
          raw: c,
          val: parseCellNumber(c.replace(/\b20\d{2}\b/g, '')),
          isCurrency: /(?:₹|Rs\.?|INR)/i.test(c),
        }))
        .filter((x) => Number.isFinite(x.val) && x.val >= 0);

      let candidates = numericCells;
      if (
        candidates.length >= 3 &&
        Number.isInteger(candidates[0].val) &&
        candidates[0].val >= 1 &&
        candidates[0].val <= 24 &&
        !candidates[0].isCurrency
      ) {
        candidates = candidates.slice(1);
      }

      if (candidates.length >= 3) {
        const d0 = candidates[0].val;
        const d1 = candidates[1].val;
        const d2 = candidates[2].val;
        if (d1 >= d0 && Math.abs((d1 - d0) - d2) <= 2) {
          candidates = candidates.slice(2);
        }
      }

      if (candidates.length >= 2) {
        const currIdx = candidates.findIndex((c) => c.isCurrency);
        if (currIdx > 0) {
          rowUnits = Math.round(candidates[0].val);
          rowAmt = Math.round(candidates[currIdx].val);
        } else {
          rowUnits = Math.round(candidates[0].val);
          rowAmt = Math.round(candidates[candidates.length - 1].val);
        }
      }
    }

    if (rowUnits > 0 || rowAmt > 0) {
      historyRows.push({
        month0: parsedMY.month0,
        year: parsedMY.year,
        rawMonth: monthCell,
        unitsKwh: rowUnits,
        billAmountInr: rowAmt,
      });
    }
  }

  return { consumerName, unitsKwh, billAmountInr, billDate, dueDate, historyRows };
}

async function fetchApepdclLiveData(
  uscno: string,
  serviceVoltageType: 'LT' | 'HT' = 'LT'
): Promise<{
  status: 'fetched' | 'not_found' | 'error';
  portalReachable: boolean;
  httpStatus: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  message: string;
}> {
  const baseUrl = 'https://www.apeasternpower.com';
  const isHt = serviceVoltageType === 'HT';
  const primaryField = isHt ? 'htscno' : 'ltscno';

  const querySingleApepdcl = async (lookupKey: string) => {
    const pageResp = await fetch(`${baseUrl}/viewBillDetailsMain`, {
      signal: AbortSignal.timeout(5500),
      headers: BROWSER_HEADERS,
    });
    const cookies = extractCookies(pageResp);

    const commonHdrs = {
      ...BROWSER_HEADERS,
      'Content-Type': 'application/x-www-form-urlencoded',
      ...(cookies ? { Cookie: cookies } : {}),
      Origin: baseUrl,
      Referer: `${baseUrl}/viewBillDetailsMain`,
    };

    const [chatResp, capResp] = await Promise.all([
      fetch(`${baseUrl}/getChatboxBill`, {
        method: 'POST',
        signal: AbortSignal.timeout(8500),
        headers: commonHdrs,
        body: isHt
          ? `htscno=${encodeURIComponent(lookupKey)}&ltscno=${encodeURIComponent(lookupKey)}&serviceType=HT`
          : `ltscno=${encodeURIComponent(lookupKey)}`,
      }).catch(() => null),
      fetch(`${baseUrl}/generateCaptcha`, {
        method: 'POST',
        signal: AbortSignal.timeout(8500),
        headers: commonHdrs,
        body: '',
      }).catch(() => null),
    ]);

    let chatData: Record<string, unknown> | null = null;
    if (chatResp && chatResp.ok) {
      const raw = (await chatResp.text()).trim();
      if (raw && raw !== 'null' && raw !== '""') {
        try {
          const parsed = JSON.parse(raw);
          if (parsed && typeof parsed === 'object') chatData = parsed;
        } catch {
          // ignore invalid json
        }
      }
    }

    const resolvedScno =
      String(
        chatData?.HTSCNO ||
          chatData?.SCNO ||
          chatData?.LTSCNO ||
          chatData?.USCNO ||
          chatData?.UKSCNO ||
          ''
      ).trim() || lookupKey;

    const captchaCode = capResp && capResp.ok ? (await capResp.text()).trim() : '';
    let htmlBillResp: Response | null = null;
    let parsedHtml: ReturnType<typeof parsePortalHtmlTablesAndFields> | null = null;
    const hist: ParsedPortalHistoryRow[] = [];

    if (captchaCode) {
      const candidateKeys = resolvedScno !== lookupKey ? [resolvedScno, lookupKey] : [lookupKey];
      for (const key of candidateKeys) {
        const resp = await fetch(`${baseUrl}/getbillDetailsPage`, {
          method: 'POST',
          signal: AbortSignal.timeout(9000),
          headers: commonHdrs,
          body: isHt
            ? `htscno=${encodeURIComponent(key)}&ltscno=${encodeURIComponent(key)}&serviceType=HT&zdeujfswey=${encodeURIComponent(captchaCode)}`
            : `ltscno=${encodeURIComponent(key)}&zdeujfswey=${encodeURIComponent(captchaCode)}`,
        }).catch(() => null);
        if (resp) htmlBillResp = resp;
        if (resp && resp.ok) {
          const htmlBody = await resp.text();
          const candidate = parsePortalHtmlTablesAndFields(htmlBody);
          if (
            !parsedHtml ||
            candidate.historyRows.length > parsedHtml.historyRows.length ||
            (candidate.billAmountInr > 0 && parsedHtml.billAmountInr === 0)
          ) {
            parsedHtml = candidate;
          }
          if (candidate.historyRows.length > 0) {
            hist.push(...candidate.historyRows);
            break;
          }
        }
      }
    }

    // Probe secondary APEPDCL bill/consumption history endpoints if fewer than 6 months came back
    if (hist.length < 6) {
      const historyEndpoints = isHt
        ? ['/getHtBillHistory', '/getBillHistory', '/viewBillHistory', '/getConsumptionHistory']
        : ['/getBillHistory', '/viewBillHistory', '/getConsumptionHistory'];
      for (const ep of historyEndpoints) {
        const hResp = await fetch(`${baseUrl}${ep}`, {
          method: 'POST',
          signal: AbortSignal.timeout(6500),
          headers: commonHdrs,
          body: `${primaryField}=${encodeURIComponent(resolvedScno)}&scno=${encodeURIComponent(resolvedScno)}`,
        }).catch(() => null);
        if (!hResp || !hResp.ok) continue;
        const hHtml = await hResp.text();
        if (hHtml.length < 40) continue;
        const parsedH = parsePortalHtmlTablesAndFields(hHtml);
        if (parsedH.historyRows.length > 0) {
          hist.push(...parsedH.historyRows);
          break;
        }
      }
    }

    const chatAmt = Math.round(Number(chatData?.TOT_BILL_AMT ?? chatData?.BILL_AMT ?? chatData?.NET_AMT ?? 0) || 0);
    const chatUnits = Math.round(Number(chatData?.BILLED_UNITS ?? chatData?.UNITS ?? chatData?.CONS_UNITS ?? 0) || 0);
    const chatBillDate = chatData?.BILL_DATE ? String(chatData.BILL_DATE) : undefined;
    const chatDueDate = chatData?.DUE_DATE ? String(chatData.DUE_DATE) : undefined;
    const chatConsumerName = chatData?.CONSUMER_NAME || chatData?.CON_NAME || chatData?.NAME
      ? String(chatData.CONSUMER_NAME || chatData.CON_NAME || chatData.NAME).trim()
      : undefined;
    const chatLoad = Number(chatData?.CONTRACTED_LOAD ?? chatData?.SANCTIONED_LOAD ?? 0) || undefined;
    const masterId = chatData?.SCMASTERID ? String(chatData.SCMASTERID) : undefined;

    const finalBillAmt = chatAmt || parsedHtml?.billAmountInr || 0;
    const finalUnits = chatUnits || parsedHtml?.unitsKwh || 0;
    const finalBillDate = chatBillDate || parsedHtml?.billDate;
    const finalDueDate = chatDueDate || parsedHtml?.dueDate;
    const consumerName = chatConsumerName || parsedHtml?.consumerName;

    return {
      lookupKey: resolvedScno,
      htmlBillResp,
      parsedHtml,
      consumerName,
      contractedLoadKw: chatLoad,
      finalBillAmt,
      finalUnits,
      finalBillDate,
      finalDueDate,
      masterId,
      hist,
    };
  };

  try {
    const attempt = await querySingleApepdcl(uscno);
    if (attempt.finalBillAmt > 0 || attempt.finalUnits > 0 || attempt.hist.length > 0) {
      const eBillMonth =
        attempt.finalBillDate && attempt.finalBillDate.length >= 4
          ? attempt.finalBillDate.substring(3)
          : '';
      const livePortalBill: LivePortalBill = {
        consumerName: attempt.consumerName,
        uscno,
        billAmountInr: attempt.finalBillAmt,
        unitsKwh: attempt.finalUnits,
        billDate: attempt.finalBillDate,
        dueDate: attempt.finalDueDate,
        masterId: attempt.masterId,
        contractedLoadKw: attempt.contractedLoadKw,
        serviceVoltageType,
        ...(isHt ? { phaseType: 'three_phase' as const } : {}),
        viewEbillUrl: eBillMonth
          ? `${baseUrl}/viewEbill?scno=${encodeURIComponent(attempt.lookupKey)}&month=${encodeURIComponent(eBillMonth)}`
          : `${baseUrl}/viewBillDetailsMain`,
        sourcePortal: isHt ? 'APEPDCL Official HT Portal' : 'APEPDCL Official Portal',
      };
      return {
        status: 'fetched',
        portalReachable: true,
        httpStatus: 200,
        livePortalBill,
        historyRows: attempt.hist,
        message:
          attempt.hist.length >= 6
            ? `Fetched ${attempt.hist.length} months of live APEPDCL ${isHt ? 'HT ' : ''}billing history${attempt.consumerName ? ` for ${attempt.consumerName}` : ''} directly from official portal.`
            : `Fetched live APEPDCL ${isHt ? 'HT ' : ''}bill (${attempt.finalUnits > 0 ? `${attempt.finalUnits} kWh · ` : ''}₹${attempt.finalBillAmt}${attempt.finalBillDate ? `, ${attempt.finalBillDate}` : ''}) directly from official portal.`,
      };
    }

    return {
      status: 'not_found',
      portalReachable: true,
      httpStatus: attempt.htmlBillResp?.status || 404,
      livePortalBill: null,
      historyRows: [],
      message: isHt
        ? `No HT consumer bill found on official APEPDCL portal for HT Service No "${uscno}". Open the APEPDCL Portal directly or paste your HT bill rows below.`
        : `No consumer bill found on official APEPDCL portal for USC Number "${uscno}".`,
    };
  } catch (err) {
    const isTimeout =
      err instanceof Error &&
      (err.name === 'TimeoutError' ||
        err.name === 'AbortError' ||
        /timeout/i.test(err.message));
    return {
      status: 'error',
      portalReachable: false,
      httpStatus: 0,
      livePortalBill: null,
      historyRows: [],
      message: isTimeout
        ? 'APEPDCL portal (apeasternpower.com) blocks connections from non-India cloud servers or timed out. Direct live fetch runs automatically on the Android app & India (asia-south1) server — or tap Open APEPDCL Portal & Paste Portal Table below.'
        : 'Official APEPDCL portal is temporarily unreachable. Open APEPDCL Portal and paste your bill rows below.',
    };
  }
}

async function fetchApspdclLiveData(
  uscno: string,
  mobileNumber?: string
): Promise<{
  status: 'fetched' | 'mobile_required' | 'not_found' | 'error';
  portalReachable: boolean;
  httpStatus: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  message: string;
}> {
  const cleanMob = (mobileNumber || '').replace(/\D/g, '');
  const queryOption = 'uscno';

  try {
    const formPage = await fetch('https://www.apspdcl.in/ConsumerDashboard/serviceDetails.jsp', {
      signal: AbortSignal.timeout(5000),
      headers: BROWSER_HEADERS,
    });
    const cookies = extractCookies(formPage);
    const html = await formPage.text();
    const csrfToken = html.match(/name="X-CSRF-TOKEN"[^>]*value="([^"]+)"/i)?.[1] || '';

    const params: Record<string, string> = {
      'X-CSRF-TOKEN': csrfToken,
      option: queryOption,
      uscno,
      ...(cleanMob ? { mobile: cleanMob } : {}),
      ans: '10',
    };

    const postResp = await fetch('https://www.apspdcl.in/ConsumerDashboard/public/consumerdetail', {
      method: 'POST',
      signal: AbortSignal.timeout(6000),
      headers: {
        ...BROWSER_HEADERS,
        'Content-Type': 'application/x-www-form-urlencoded',
        ...(cookies ? { Cookie: cookies } : {}),
        Referer: 'https://www.apspdcl.in/ConsumerDashboard/serviceDetails.jsp',
      },
      body: new URLSearchParams(params).toString(),
    });

    const resHtml = await postResp.text();
    const resPlain = stripTags(resHtml);

    if (!(/Invalid Details/i.test(resPlain) || resHtml.includes('id="uscsec"'))) {
      const parsed = parsePortalHtmlTablesAndFields(resHtml);
      if (parsed.unitsKwh > 0 || parsed.billAmountInr > 0 || parsed.historyRows.length > 0) {
        const livePortalBill: LivePortalBill = {
          consumerName: parsed.consumerName,
          uscno,
          unitsKwh: parsed.unitsKwh,
          billAmountInr: parsed.billAmountInr,
          billDate: parsed.billDate,
          dueDate: parsed.dueDate,
          viewEbillUrl: 'https://www.apspdcl.in/ConsumerDashboard/serviceDetails.jsp',
          sourcePortal: 'APSPDCL Official Portal',
        };

        return {
          status: 'fetched',
          portalReachable: true,
          httpStatus: postResp.status,
          livePortalBill,
          historyRows: parsed.historyRows,
          message: `Fetched live consumer bill directly from APSPDCL (${parsed.unitsKwh} kWh · ₹${parsed.billAmountInr}).`,
        };
      }
    }

    return {
      status: 'not_found',
      portalReachable: true,
      httpStatus: postResp.status,
      livePortalBill: null,
      historyRows: [],
      message:
        'APSPDCL returned no active bill rows. Verify your 8-digit USC Number and optional 10-digit linked mobile number.',
    };
  } catch {
    return {
      status: 'error',
      portalReachable: false,
      httpStatus: 0,
      livePortalBill: null,
      historyRows: [],
      message: 'APSPDCL portal request timed out. Try again or paste your portal rows.',
    };
  }
}

function sortPortalHistoryChronologically(rows: ParsedPortalHistoryRow[]): ParsedPortalHistoryRow[] {
  return [...rows].sort((a, b) => {
    const aKey = (a.year ?? 0) * 12 + (a.month0 ?? 0);
    const bKey = (b.year ?? 0) * 12 + (b.month0 ?? 0);
    return aKey - bKey;
  });
}

function buildCalibrated12Months(params: {
  rollingWindow: ReturnType<typeof computeServerRollingWindow>;
  stateId: string;
  category: string;
  sanctionedLoadKw: number;
  correctionFactor?: number;
  fixedOffsetInr?: number;
  livePortalBill: LivePortalBill | null;
  historyRows: ParsedPortalHistoryRow[];
  latestUnitsKwh: number;
  latestBillInr: number;
  sampleAnchorUnits: number;
}) {
  const {
    rollingWindow,
    stateId,
    category,
    sanctionedLoadKw,
    correctionFactor = 1,
    fixedOffsetInr = 0,
    livePortalBill,
    historyRows,
    latestUnitsKwh,
    latestBillInr,
    sampleAnchorUnits,
  } = params;

  const curve = SEASONAL_CURVES[stateId] || SEASONAL_CURVES.telangana;
  // Strictly preserve the exact requested rolling window (12 months from search month back to last)
  const effectiveSlots = rollingWindow.slots.slice();

  const totalSlots = effectiveSlots.length;
  const endSlot = effectiveSlots[totalSlots - 1];
  const runningFactor = curve[endSlot.calendarMonth0] || 0.86;

  // Map any real portal history rows onto effective slots
  const matchedBySlot = new Map<number, ParsedPortalHistoryRow>();
  if (historyRows.length > 0) {
    historyRows.forEach((row) => {
      const exactIdx = effectiveSlots.findIndex(
        (s) =>
          s.calendarMonth0 === row.month0 &&
          (row.year === undefined || s.year === row.year)
      );
      if (exactIdx >= 0) {
        matchedBySlot.set(exactIdx, row);
      }
    });
    // If month strings had no exact year/month match, align trailing rows ending at last slot
    if (matchedBySlot.size === 0) {
      const sliced = historyRows.slice(-totalSlots);
      const startIdx = Math.max(0, totalSlots - sliced.length);
      sliced.forEach((row, i) => {
        matchedBySlot.set(startIdx + i, row);
      });
    }
  }

  const hasLivePortalData = Boolean(livePortalBill) || historyRows.length > 0;

  // Determine exact baseline units for sample/manual fallback (never fabricated for live portal accounts)
  let anchorUnits = sampleAnchorUnits;
  if (historyRows.length > 0) {
    const billedHist = historyRows.filter((r) => r.unitsKwh > 0);
    const basisHist = (billedHist.length > 0 ? billedHist : historyRows).slice(-12);
    const avgHistU =
      basisHist.reduce((s, r) => s + r.unitsKwh, 0) / Math.max(1, basisHist.length);
    if (avgHistU > 0) anchorUnits = Math.max(20, Math.round(avgHistU));
  } else if (livePortalBill) {
    const liveU =
      livePortalBill.unitsKwh > 0
        ? livePortalBill.unitsKwh
        : livePortalBill.billAmountInr > 0
        ? estimateServerUnitsFromBill(
            livePortalBill.billAmountInr,
            stateId,
            category,
            sanctionedLoadKw,
            correctionFactor,
            fixedOffsetInr
          )
        : 0;
    if (liveU > 0) anchorUnits = Math.max(20, Math.round(liveU / runningFactor));
  } else if (latestUnitsKwh > 0) {
    anchorUnits = Math.max(20, Math.round(latestUnitsKwh / runningFactor));
  } else if (latestBillInr > 0) {
    const u = estimateServerUnitsFromBill(
      latestBillInr,
      stateId,
      category,
      sanctionedLoadKw,
      correctionFactor,
      fixedOffsetInr
    );
    anchorUnits = Math.max(20, Math.round(u / runningFactor));
  }

  const parsedLiveBillMY = livePortalBill?.billDate
    ? parseMonthYearToken(livePortalBill.billDate)
    : {};

  return effectiveSlots.map((slot) => {
    const slotIdx = slot.sequenceNo - 1;
    const portalRow = matchedBySlot.get(slotIdx);
    if (portalRow) {
      const unitsKwh =
        portalRow.unitsKwh > 0
          ? portalRow.unitsKwh
          : portalRow.demandInr === 0
          ? 0
          : estimateServerUnitsFromBill(
              portalRow.billAmountInr,
              stateId,
              category,
              sanctionedLoadKw,
              correctionFactor,
              fixedOffsetInr
            );
      const billAmountInr =
        portalRow.billAmountInr > 0
          ? portalRow.billAmountInr
          : portalRow.demandInr === 0
          ? 0
          : computeServerStateBill(
              unitsKwh,
              stateId,
              category,
              sanctionedLoadKw,
              correctionFactor,
              fixedOffsetInr
            );
      return {
        ...slot,
        unitsKwh,
        billAmountInr,
        isVerifiedPortalData: true,
        ...(typeof portalRow.demandInr === 'number' ? { demandInr: portalRow.demandInr } : {}),
        ...(typeof portalRow.paidInr === 'number' ? { paidInr: portalRow.paidInr } : {}),
        ...(typeof portalRow.openingBalanceInr === 'number'
          ? { openingBalanceInr: portalRow.openingBalanceInr }
          : {}),
        ...(typeof portalRow.closingBalanceInr === 'number'
          ? { closingBalanceInr: portalRow.closingBalanceInr }
          : {}),
        ...(typeof portalRow.adjustmentInr === 'number'
          ? { adjustmentInr: portalRow.adjustmentInr }
          : {}),
        ...(portalRow.receiptNo ? { receiptNo: portalRow.receiptNo } : {}),
        ...(portalRow.paidDate ? { paidDate: portalRow.paidDate } : {}),
      };
    }

    const liveBillMatchesSlot =
      Boolean(livePortalBill) &&
      !livePortalBill?.isFromHistoryFallback &&
      (typeof parsedLiveBillMY.month0 !== 'number' ||
        (parsedLiveBillMY.month0 === slot.calendarMonth0 &&
          (typeof parsedLiveBillMY.year !== 'number' || parsedLiveBillMY.year === slot.year)));

    if (slot.isRunningMonth && livePortalBill && liveBillMatchesSlot) {
      const unitsKwh =
        livePortalBill.unitsKwh > 0
          ? livePortalBill.unitsKwh
          : livePortalBill.currentMonthDemandInr === 0
          ? 0
          : estimateServerUnitsFromBill(
              livePortalBill.billAmountInr,
              stateId,
              category,
              sanctionedLoadKw,
              correctionFactor,
              fixedOffsetInr
            );
      const billAmountInr =
        livePortalBill.billAmountInr > 0
          ? livePortalBill.billAmountInr
          : computeServerStateBill(
              unitsKwh,
              stateId,
              category,
              sanctionedLoadKw,
              correctionFactor,
              fixedOffsetInr
            );
      return {
        ...slot,
        unitsKwh,
        billAmountInr,
        isVerifiedPortalData: true,
      };
    }

    // Never fabricate seasonal numbers for unreturned slots when a real DISCOM portal account was queried!
    if (hasLivePortalData) {
      return {
        ...slot,
        unitsKwh: 0,
        billAmountInr: 0,
        isVerifiedPortalData: false,
      };
    }

    // Only apply manual latestUnits/Bill to running slot when there is NO live portal data
    if (slot.isRunningMonth && (latestUnitsKwh > 0 || latestBillInr > 0)) {
      const unitsKwh =
        latestUnitsKwh > 0
          ? Math.round(latestUnitsKwh)
          : estimateServerUnitsFromBill(
              latestBillInr,
              stateId,
              category,
              sanctionedLoadKw,
              correctionFactor,
              fixedOffsetInr
            );
      const billAmountInr =
        latestBillInr > 0
          ? Math.round(latestBillInr)
          : computeServerStateBill(
              unitsKwh,
              stateId,
              category,
              sanctionedLoadKw,
              correctionFactor,
              fixedOffsetInr
            );
      return {
        ...slot,
        unitsKwh,
        billAmountInr,
        isVerifiedPortalData: false,
      };
    }

    const seasonalFactor = curve[slot.calendarMonth0];
    const unitsKwh = Math.max(20, Math.round(anchorUnits * seasonalFactor));
    const billAmountInr = computeServerStateBill(
      unitsKwh,
      stateId,
      category,
      sanctionedLoadKw,
      correctionFactor,
      fixedOffsetInr
    );
    return {
      ...slot,
      unitsKwh,
      billAmountInr,
      isVerifiedPortalData: false,
    };
  });
}

async function handleServiceUsageLookup(req: express.Request, res: express.Response) {
  const body = req.body || {};
  const rawUscInput = body.uscNumber ? String(body.uscNumber) : '';
  const rawServiceInput = body.serviceNumber ? String(body.serviceNumber) : '';
  const rawStateId = String(body.stateId || 'telangana').trim().toLowerCase();
  const stateId = rawStateId === 'odisha' ? 'odissa' : rawStateId;
  const rawDiscomId = String(body.discomId || '').trim().toLowerCase();
  const discomId =
    rawDiscomId === 'tsspdcl'
      ? 'tgspdcl'
      : rawDiscomId === 'tsnpdcl'
        ? 'tgnpdcl'
        : rawDiscomId ||
          (stateId === 'andhra_pradesh'
            ? 'apspdcl'
            : stateId === 'odissa'
              ? 'tpcodl'
              : stateId === 'chhattisgarh'
                ? 'cspdcl'
                : 'tgspdcl');
  const category = String(body.category || 'domestic');
  const requestedSanctionedLoadKw = Number(body.sanctionedLoadKw || 4);
  const correctionFactor = Number(body.correctionFactor ?? 1);
  const fixedOffsetInr = Number(body.fixedOffsetInr ?? 0);
  const latestBillInr = Number(body.latestBillInr || 0);
  const latestUnitsKwh = Number(body.latestUnitsKwh || 0);
  const sampleAnchorUnits = Number(body.anchorMonthlyUnits || 0);
  const isSamplePreset = Boolean(body.isSamplePreset);
  const anchorYearMonth = body.anchorYearMonth ? String(body.anchorYearMonth) : undefined;
  const useCustomAnchor = Boolean(body.useCustomAnchor);
  const requestedMonths: 12 | 13 | 24 =
    Number(body.requestedMonths) >= 24 ? 24 : Number(body.requestedMonths) === 13 ? 13 : 12;
  const captchaId = body.captchaId ? String(body.captchaId) : undefined;
  const captchaAnswer = body.captchaAnswer ? String(body.captchaAnswer) : undefined;
  const mobileNumber = body.mobileNumber ? String(body.mobileNumber) : undefined;
  const rawVoltageType = String(body.serviceVoltageType || body.connectionType || '').trim().toUpperCase();
  const portalUrl = body.portalUrl;
  const billHistoryUrl = body.billHistoryUrl;

  const primaryInput = rawUscInput.trim() || rawServiceInput.trim();
  const normalizedPrimary = normalizeServerConnectionNumber(primaryInput);
  const serviceVoltageType: 'LT' | 'HT' =
    rawVoltageType === 'HT' ||
    Boolean(body.htMode) ||
    /^[A-Z]{3}\d{2,6}$/.test(normalizedPrimary) ||
    /^HT[A-Z0-9]{3,14}$/.test(normalizedPrimary)
      ? 'HT'
      : 'LT';

  if (!primaryInput || !isValidServerServiceNumber(primaryInput, serviceVoltageType)) {
    res.status(400).json({
      ok: false,
      error:
        serviceVoltageType === 'HT'
          ? 'Invalid HT Service Number format. Rejected before portal request.'
          : 'Invalid USC Number format. Rejected before portal request.',
    });
    return;
  }

  const fallbackPortalUrl = DEFAULT_DISCOM_PORTAL_URLS[discomId] || DEFAULT_DISCOM_PORTAL_URLS.tgspdcl;
  const targetUrl = String(billHistoryUrl || portalUrl || fallbackPortalUrl || '').trim();
  let parsedOrigin = '';
  try {
    parsedOrigin = new URL(targetUrl).origin;
  } catch {
    res.status(400).json({ ok: false, error: 'Invalid DISCOM portal URL.' });
    return;
  }

  if (!ALLOWED_DISCOM_ORIGINS.has(parsedOrigin)) {
    res.status(403).json({ ok: false, error: 'URL is outside the supported DISCOM registry.' });
    return;
  }

  const resolvedParams = resolveServerUscParam(
    rawUscInput,
    rawServiceInput,
    stateId,
    serviceVoltageType
  );
  const uscno = resolvedParams.uscNumber;
  const initialWindow = computeServerRollingWindow(new Date(), requestedMonths, anchorYearMonth);
  const hasUserManualCalibration = latestUnitsKwh > 0 || latestBillInr > 0;

  // Path A: User explicitly clicked a 4-state Demo Sample Preset
  if (isSamplePreset && !captchaId && !hasUserManualCalibration) {
    const usage12Months = buildCalibrated12Months({
      rollingWindow: initialWindow,
      stateId,
      category,
      sanctionedLoadKw: requestedSanctionedLoadKw,
      livePortalBill: null,
      historyRows: [],
      latestUnitsKwh: 0,
      latestBillInr: 0,
      sampleAnchorUnits: sampleAnchorUnits || 420,
    });
    res.json({
      ok: true,
      serviceNumber: uscno,
      uscNumber: uscno,
      serviceVoltageType,
      identifiedNumberType: resolvedParams.primaryType,
      identifiedNumberTypeLabel: resolvedParams.primaryTypeLabel,
      stateId,
      discomId,
      portalReachable: true,
      httpStatus: 200,
      requiresPortalVerification: false,
      verificationStep: 'none',
      dataSourceMode: 'inbuilt_reference',
      livePortalBill: null,
      captchaChallenge: null,
      sanctionedLoadKw: requestedSanctionedLoadKw,
      checkedAt: initialWindow.serverTimestampIso,
      rollingWindow: initialWindow,
      usage12Months,
      message: `Loaded ${discomId.toUpperCase()} demo ${initialWindow.totalMonths}-month tariff sample (${initialWindow.startMonth} → ${initialWindow.endMonth}). Enter your real USC Number to fetch actual meter usage.`,
    });
    return;
  }

  // Path B: Live portal fetch using strict USC or HT Service Number
  let livePortalBill: LivePortalBill | null = null;
  let historyRows: ParsedPortalHistoryRow[] = [];
  let verificationStep:
    | 'none'
    | 'captcha_required'
    | 'mobile_required'
    | 'not_found'
    | 'portal_manual_or_paste' = 'none';
  let captchaChallenge: CaptchaChallenge | null = null;
  let portalReachable = false;
  let httpStatus = 0;
  let message = '';

  if (discomId === 'tgspdcl') {
    const tg =
      serviceVoltageType === 'HT'
        ? await fetchTgspdclHtLiveData(uscno, {
            captchaId,
            captchaAnswer,
          })
        : await fetchTgspdclLiveData(uscno, {
            captchaId,
            captchaAnswer,
            mobileNumber,
          });
    portalReachable = tg.portalReachable;
    httpStatus = tg.httpStatus;
    livePortalBill = tg.livePortalBill;
    historyRows = tg.historyRows;
    captchaChallenge = tg.captchaChallenge;
    message = tg.message;
    if (tg.status === 'captcha_required') verificationStep = 'captcha_required';
    else if (tg.status === 'not_found') verificationStep = 'not_found';
    else if (tg.status === 'error') verificationStep = 'portal_manual_or_paste';
  } else if (discomId === 'tgnpdcl') {
    const tgn = await fetchTgnpdclLiveData(uscno, serviceVoltageType);
    portalReachable = tgn.portalReachable;
    httpStatus = tgn.httpStatus;
    livePortalBill = tgn.livePortalBill;
    historyRows = tgn.historyRows;
    message = tgn.message;
    if (tgn.status === 'not_found') verificationStep = 'not_found';
    else if (tgn.status === 'error') verificationStep = 'portal_manual_or_paste';
  } else if (discomId === 'apepdcl') {
    const ep = await fetchApepdclLiveData(uscno, serviceVoltageType);
    portalReachable = ep.portalReachable;
    httpStatus = ep.httpStatus;
    livePortalBill = ep.livePortalBill;
    historyRows = ep.historyRows;
    message = ep.message;
    if (ep.status === 'not_found') verificationStep = 'not_found';
    else if (ep.status === 'error') verificationStep = 'portal_manual_or_paste';
  } else if (discomId === 'apspdcl') {
    const sp = await fetchApspdclLiveData(uscno, mobileNumber);
    portalReachable = sp.portalReachable;
    httpStatus = sp.httpStatus;
    livePortalBill = sp.livePortalBill;
    historyRows = sp.historyRows;
    message = sp.message;
    if (sp.status === 'mobile_required') verificationStep = 'mobile_required';
    else if (sp.status === 'not_found') verificationStep = 'not_found';
    else if (sp.status === 'error') verificationStep = 'portal_manual_or_paste';
  } else {
    // APCPDCL / Odisha / Chandigarh live portal reachability check
    try {
      const response = await fetch(targetUrl, {
        method: 'GET',
        signal: AbortSignal.timeout(5000),
        headers: {
          ...BROWSER_HEADERS,
          Referer: String(portalUrl || targetUrl),
        },
      });
      httpStatus = response.status;
      portalReachable = response.ok || response.status < 500;
      verificationStep = 'portal_manual_or_paste';
      message = portalReachable
        ? `Connected to official ${discomId.toUpperCase()} portal (HTTP ${response.status}). Consumer portal login/CAPTCHA is required for personal history — enter your actual Latest Bill ₹ / Units or paste your 12-month portal rows below.`
        : `Official ${discomId.toUpperCase()} portal returned HTTP ${response.status}. Paste your portal rows or enter your Latest Bill ₹ / Units below.`;
    } catch {
      portalReachable = false;
      httpStatus = 0;
      verificationStep = 'portal_manual_or_paste';
      message = `Official ${discomId.toUpperCase()} portal unreachable from cloud proxy right now. Open portal link directly & paste rows, or enter your actual Latest Bill ₹ / Units below.`;
    }
  }

  // Determine honest data source mode & NEVER fabricate fake 420 kWh meter data!
  let dataSourceMode:
    | 'live_portal_history'
    | 'live_portal_bill'
    | 'user_bill_calibrated'
    | 'portal_auth_required' = 'portal_auth_required';

  if (historyRows.length >= 6) {
    dataSourceMode = 'live_portal_history';
  } else if (livePortalBill) {
    dataSourceMode = 'live_portal_bill';
  } else if (hasUserManualCalibration) {
    dataSourceMode = 'user_bill_calibrated';
    verificationStep = 'none';
  }

  const sortedHistory = dedupeAndMergeHistoryRows(historyRows);
  const effectiveMonthsCount: 12 | 13 | 24 =
    requestedMonths === 24 ? 24 : requestedMonths === 13 ? 13 : 12;

  const portalSanctionedLoadKw =
    typeof livePortalBill?.contractedLoadKw === 'number' && livePortalBill.contractedLoadKw > 0
      ? livePortalBill.contractedLoadKw
      : requestedSanctionedLoadKw;
  const resolvedCategory =
    serviceVoltageType === 'HT' ||
    (typeof livePortalBill?.categoryCode === 'number' &&
      livePortalBill.categoryCode >= 2 &&
      livePortalBill.categoryCode !== 5)
      ? 'commercial'
      : category;

  // Anchor rolling window to latest verified portal bill / history month when no custom historical anchor is picked
  let resolvedAnchor = useCustomAnchor ? anchorYearMonth : undefined;
  if (!resolvedAnchor) {
    const liveMY =
      livePortalBill && !livePortalBill.isFromHistoryFallback && livePortalBill.billDate
        ? parseMonthYearToken(livePortalBill.billDate)
        : {};
    const liveYMKey =
      typeof liveMY.year === 'number' && typeof liveMY.month0 === 'number'
        ? liveMY.year * 12 + liveMY.month0
        : -1;
    const latestHist = sortedHistory.length > 0 ? sortedHistory[sortedHistory.length - 1] : null;
    const histYMKey =
      latestHist && typeof latestHist.year === 'number' && typeof latestHist.month0 === 'number'
        ? latestHist.year * 12 + latestHist.month0
        : -1;

    if (liveYMKey >= histYMKey && typeof liveMY.year === 'number' && typeof liveMY.month0 === 'number') {
      resolvedAnchor = `${liveMY.year}-${String(liveMY.month0 + 1).padStart(2, '0')}`;
    } else if (latestHist && typeof latestHist.year === 'number' && typeof latestHist.month0 === 'number') {
      resolvedAnchor = `${latestHist.year}-${String(latestHist.month0 + 1).padStart(2, '0')}`;
    } else {
      resolvedAnchor = anchorYearMonth;
    }
  }

  const finalWindow = computeServerRollingWindow(new Date(), effectiveMonthsCount, resolvedAnchor);

  const canEmitUsage =
    Boolean(livePortalBill) || sortedHistory.length > 0 || hasUserManualCalibration;

  const usage12Months = canEmitUsage
    ? buildCalibrated12Months({
        rollingWindow: finalWindow,
        stateId,
        category: resolvedCategory,
        sanctionedLoadKw: portalSanctionedLoadKw,
        correctionFactor,
        fixedOffsetInr,
        livePortalBill,
        historyRows: sortedHistory,
        latestUnitsKwh: livePortalBill || sortedHistory.length > 0 ? 0 : latestUnitsKwh,
        latestBillInr: livePortalBill || sortedHistory.length > 0 ? 0 : latestBillInr,
        sampleAnchorUnits: 0,
      })
    : null;

  const verifiedMonthsCount = usage12Months
    ? usage12Months.filter((m) => m.isVerifiedPortalData).length
    : 0;

  const emittedWindow =
    usage12Months && usage12Months.length > 0
      ? {
          ...finalWindow,
          startMonth: usage12Months[0].month,
          endMonth: usage12Months[usage12Months.length - 1].month,
          totalMonths: usage12Months.length,
          runningMonthLabel: usage12Months[usage12Months.length - 1].month,
        }
      : finalWindow;

  const verifiedRows = (usage12Months || []).filter((m) => m.isVerifiedPortalData);
  const nonZeroMonths = (verifiedRows.length > 0 ? verifiedRows : usage12Months || []).filter(
    (m) => m.unitsKwh > 0
  );
  const averageMonthlyUnits =
    nonZeroMonths.length > 0
      ? Math.round(
          (nonZeroMonths.reduce((acc, m) => acc + m.unitsKwh, 0) / nonZeroMonths.length) * 10
        ) / 10
      : livePortalBill?.unitsKwh || 0;
  const nonZeroBills = (verifiedRows.length > 0 ? verifiedRows : usage12Months || []).filter(
    (m) => m.billAmountInr > 0
  );
  const averageMonthlyBill =
    nonZeroBills.length > 0
      ? roundRupee2(
          nonZeroBills.reduce((acc, m) => acc + m.billAmountInr, 0) / nonZeroBills.length
        )
      : roundRupee2(livePortalBill?.billAmountInr || 0);

  res.json({
    ok: true,
    serviceNumber: livePortalBill?.uscno || uscno,
    uscNumber: livePortalBill?.uscno || uscno,
    serviceVoltageType: livePortalBill?.serviceVoltageType || serviceVoltageType,
    identifiedNumberType: resolvedParams.primaryType,
    identifiedNumberTypeLabel: resolvedParams.primaryTypeLabel,
    stateId,
    discomId,
    portalReachable,
    httpStatus,
    requiresPortalVerification: verificationStep !== 'none',
    verificationStep,
    captchaChallenge,
    dataSourceMode,
    livePortalBill,
    consumerName: livePortalBill?.consumerName || '',
    address: livePortalBill?.consumerAddress || '',
    averageMonthlyUnits,
    averageMonthlyBill,
    sanctionedLoadKw: portalSanctionedLoadKw,
    phaseType: livePortalBill?.phaseType,
    verifiedMonthsCount,
    checkedAt: finalWindow.serverTimestampIso,
    rollingWindow: emittedWindow,
    usage12Months,
    message,
  });
}

async function handleRealtimeTariffLookup(req: express.Request, res: express.Response) {
  const stateId = String(req.query.stateId || 'telangana');
  const providerId = String(req.query.providerId || 'tgspdcl');
  const category = String(req.query.category || 'domestic');
  const monthlyUnits = Math.max(50, Math.round(Number(req.query.monthlyUnits || 400)));
  const sanctionedLoadKw = Math.max(1, Number(req.query.sanctionedLoadKw || 4));
  const city = String(req.query.city || '').trim();

  const regulatorMap: Record<string, { name: string; url: string; dutyNote: string }> = {
    telangana: {
      name: 'TGERC (Telangana ERC)',
      url: 'https://www.tgerc.telangana.gov.in/',
      dutyNote: '₹0.06/kWh ED + Customer Charge',
    },
    andhra_pradesh: {
      name: 'APERC (Andhra Pradesh ERC)',
      url: 'https://www.aperc.gov.in/',
      dutyNote: '₹0.06/kWh ED + Customer Charge',
    },
    odissa: {
      name: 'OERC (Odisha ERC)',
      url: 'https://www.orierc.org/',
      dutyNote: '4% Electricity Duty',
    },
    chandigarh: {
      name: 'JERC (Chandigarh / UT)',
      url: 'https://jercuts.gov.in/',
      dutyNote: 'JERC Retail Tariff',
    },
  };

  const reg = regulatorMap[stateId] || regulatorMap.telangana;
  const estBill = computeServerStateBill(monthlyUnits, stateId, category, sanctionedLoadKw);
  const blendedRatePerKwh = Number((estBill / monthlyUnits).toFixed(2));
  const feedInMap: Record<string, number> = {
    telangana: 3.1,
    andhra_pradesh: 2.95,
    odissa: 2.8,
    chandigarh: 3.25,
  };
  const baseSlabMap: Record<string, { domestic: number; commercial: number }> = {
    telangana: { domestic: 7.7, commercial: 9.8 },
    andhra_pradesh: { domestic: 7.45, commercial: 9.4 },
    odissa: { domestic: 5.4, commercial: 8.1 },
    chandigarh: { domestic: 4.8, commercial: 6.9 },
  };
  const baseSlab =
    category === 'commercial'
      ? (baseSlabMap[stateId] || baseSlabMap.telangana).commercial
      : (baseSlabMap[stateId] || baseSlabMap.telangana).domestic;

  let portalReachable = false;
  try {
    const probe = await fetch(reg.url, {
      method: 'HEAD',
      signal: AbortSignal.timeout(2500),
      headers: BROWSER_HEADERS,
    });
    portalReachable = probe.ok || probe.status < 500;
  } catch {
    portalReachable = false;
  }

  const now = new Date();
  const rw = computeServerRollingWindow(now, 12);

  res.json({
    ok: true,
    stateId,
    providerId,
    category,
    city,
    monthlyUnits,
    sanctionedLoadKw,
    blendedRatePerKwh,
    baseSlabRatePerKwh: baseSlab,
    feedInTariffPerKwh: feedInMap[stateId] || 3.1,
    estimatedMonthlyBillInr: estBill,
    effectivePeriod: 'FY 2025–26 Retail Supply Tariff Order',
    regulatorName: reg.name,
    regulatorUrl: reg.url,
    portalReachable,
    syncedAtIst: rw.serverTimeIst,
    sourceNote: `${providerId.toUpperCase()} (${reg.name}) · ${monthlyUnits} kWh slab rate ₹${blendedRatePerKwh}/kWh`,
  });
}

async function handleMapTileProxy(req: express.Request, res: express.Response) {
  const source = String(req.query.source || 'hybrid');
  const z = Number(req.query.z);
  const x = Number(req.query.x);
  const y = Number(req.query.y);

  if (
    !Number.isInteger(z) ||
    !Number.isInteger(x) ||
    !Number.isInteger(y) ||
    z < 14 ||
    z > 21
  ) {
    res.status(400).json({ ok: false, error: 'Invalid tile coordinates.' });
    return;
  }

  const maxIdx = 1 << z;
  if (x < 0 || x >= maxIdx || y < 0 || y >= maxIdx) {
    res.status(400).json({ ok: false, error: 'Tile index out of Web Mercator bounds.' });
    return;
  }

  let tileUrl = '';
  let fallbackUrl = '';
  if (source === 'hybrid') {
    tileUrl = `https://mt1.google.com/vt/lyrs=y&x=${x}&y=${y}&z=${z}&scale=2`;
    fallbackUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${Math.min(19, z)}/${y}/${x}`;
  } else if (source === 'satellite') {
    tileUrl = `https://mt1.google.com/vt/lyrs=s&x=${x}&y=${y}&z=${z}&scale=2`;
    fallbackUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${Math.min(19, z)}/${y}/${x}`;
  } else if (source === 'esri_clarity') {
    tileUrl = `https://clarity.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/${z}/${y}/${x}`;
    fallbackUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${z}/${y}/${x}`;
  } else if (source === 'esri') {
    tileUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${z}/${y}/${x}`;
    fallbackUrl = `https://clarity.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/${z}/${y}/${x}`;
  } else if (source === 'nasa_gibs') {
    const gibsZ = Math.min(9, z);
    const shift = Math.max(0, z - gibsZ);
    const gx = x >> shift;
    const gy = y >> shift;
    tileUrl = `https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_SNPP_CorrectedReflectance_TrueColor/default/2025-11-15/GoogleMapsCompatible_Level9/${gibsZ}/${gy}/${gx}.jpg`;
    fallbackUrl = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${Math.min(19, z)}/${y}/${x}`;
  } else if (source === 'streets') {
    tileUrl = `https://tile.openstreetmap.org/${z}/${x}/${y}.png`;
  } else {
    res.status(400).json({ ok: false, error: 'Unsupported map source.' });
    return;
  }

  const tryFetchTile = async (url: string) => {
    const resp = await fetch(url, {
      method: 'GET',
      signal: AbortSignal.timeout(7000),
      headers: {
        'User-Agent': BROWSER_HEADERS['User-Agent'],
        Accept: 'image/webp,image/png,image/jpeg,image/*;q=0.8',
      },
    });
    if (!resp.ok) return null;
    const contentType = resp.headers.get('content-type') || 'image/jpeg';
    if (!contentType.startsWith('image/')) return null;
    const arrBuf = await resp.arrayBuffer();
    if (!arrBuf || arrBuf.byteLength < 64) return null;
    return { contentType, buffer: Buffer.from(arrBuf) };
  };

  try {
    let result = await tryFetchTile(tileUrl);
    if (!result && fallbackUrl) {
      result = await tryFetchTile(fallbackUrl);
    }
    if (!result) {
      res.status(502).json({ ok: false, error: 'Satellite tile unavailable.' });
      return;
    }
    res.setHeader('Content-Type', result.contentType);
    res.setHeader('Cache-Control', 'public, max-age=3600');
    res.send(result.buffer);
  } catch {
    res.status(502).json({ ok: false, error: 'Tile fetch timeout.' });
  }
}

interface ImageryMetadataResult {
  captureDateIso?: string;
  captureMonthLabel?: string;
  releaseMonthLabel?: string;
  resolutionM?: number;
  sourceName?: string;
  sensorName?: string;
  compactMapLabel: string;
}

const imageryMetadataCache = new Map<string, { ts: number; data: ImageryMetadataResult }>();

function formatYyyymmddToMonthYear(raw: string): { iso?: string; monthLabel?: string } {
  const clean = String(raw || '').trim();
  const m8 = /^(\d{4})(\d{2})(\d{2})$/.exec(clean);
  if (m8) {
    const yr = Number(m8[1]);
    const mo = Number(m8[2]);
    const dy = Number(m8[3]);
    if (yr >= 2005 && yr <= 2035 && mo >= 1 && mo <= 12) {
      return {
        iso: `${yr}-${String(mo).padStart(2, '0')}-${String(dy).padStart(2, '0')}`,
        monthLabel: `${MONTH_NAMES[mo - 1]} ${yr}`,
      };
    }
  }
  const mSlash = /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(clean);
  if (mSlash) {
    const mo = Number(mSlash[1]);
    const dy = Number(mSlash[2]);
    const yr = Number(mSlash[3]);
    if (yr >= 2005 && yr <= 2035 && mo >= 1 && mo <= 12) {
      return {
        iso: `${yr}-${String(mo).padStart(2, '0')}-${String(dy).padStart(2, '0')}`,
        monthLabel: `${MONTH_NAMES[mo - 1]} ${yr}`,
      };
    }
  }
  return {};
}

function formatArcgisReleaseLabel(releaseName: string): string | undefined {
  const m = /(\d{4})\.R(\d{2})/i.exec(String(releaseName || ''));
  if (!m) return undefined;
  const yr = Number(m[1]);
  const rNum = Number(m[2]);
  if (yr >= 2018 && yr <= 2035 && rNum >= 1 && rNum <= 12) {
    return `${MONTH_NAMES[rNum - 1]} ${yr}`;
  }
  return undefined;
}

async function fetchArcgisImageryMetadata(
  lat: number,
  lon: number,
  provider: string
): Promise<ImageryMetadataResult> {
  const cacheKey = `${lat.toFixed(3)},${lon.toFixed(3)},${provider}`;
  const cached = imageryMetadataCache.get(cacheKey);
  if (cached && Date.now() - cached.ts < 30 * 60 * 1000) {
    return cached.data;
  }

  let captureDateIso: string | undefined;
  let captureMonthLabel: string | undefined;
  let releaseMonthLabel: string | undefined;
  let resolutionM: number | undefined;
  let sourceName: string | undefined;
  let sensorName: string | undefined;

  try {
    const geometry = encodeURIComponent(
      JSON.stringify({ x: lon, y: lat, spatialReference: { wkid: 4326 } })
    );
    const extent = `${(lon - 0.005).toFixed(5)},${(lat - 0.005).toFixed(5)},${(lon + 0.005).toFixed(5)},${(lat + 0.005).toFixed(5)}`;
    const url = `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/identify?f=json&geometry=${geometry}&geometryType=esriGeometryPoint&sr=4326&tolerance=1&mapExtent=${extent}&imageDisplay=400,400,96&layers=all&returnGeometry=false`;

    const resp = await fetch(url, {
      method: 'GET',
      signal: AbortSignal.timeout(5500),
      headers: {
        Accept: 'application/json',
        'User-Agent': BROWSER_HEADERS['User-Agent'],
      },
    });
    if (resp.ok) {
      const json = (await resp.json()) as {
        results?: Array<{
          layerId?: number;
          layerName?: string;
          attributes?: Record<string, string>;
        }>;
      };
      const results = Array.isArray(json.results) ? json.results : [];
      const best =
        results.find((r) => {
          const attrs = r.attributes || {};
          const dt = attrs['DATE (YYYYMMDD)'] || attrs.SRC_DATE2 || '';
          const resVal = parseFloat(attrs['RESOLUTION (M)'] || '99');
          return dt && dt !== 'Null' && Number.isFinite(resVal) && resVal <= 1.2;
        }) || results[0];

      if (best?.attributes) {
        const attrs = best.attributes;
        const parsedDate = formatYyyymmddToMonthYear(
          attrs['DATE (YYYYMMDD)'] || attrs.SRC_DATE2 || ''
        );
        captureDateIso = parsedDate.iso;
        captureMonthLabel = parsedDate.monthLabel;
        releaseMonthLabel = formatArcgisReleaseLabel(attrs.ReleaseName || '');
        const resNum = parseFloat(attrs['RESOLUTION (M)'] || '');
        if (Number.isFinite(resNum) && resNum > 0 && resNum < 50) {
          resolutionM = Number(resNum.toFixed(2));
        }
        const rawSrc = attrs.SOURCE_INFO || attrs.SOURCE || '';
        if (rawSrc && rawSrc !== 'Null') sourceName = rawSrc;
        const rawDesc = attrs.DESCRIPTION || '';
        if (rawDesc && rawDesc !== 'Null') sensorName = rawDesc;
      }
    }
  } catch {
    // Graceful fallback when metadata service is temporarily unreachable
  }

  const resTag = resolutionM ? ` · ${Math.round(resolutionM * 100)}cm HD` : '';
  let compactMapLabel = 'Satellite HD · Live Stream';

  if (provider === 'esri_latest') {
    if (releaseMonthLabel && captureMonthLabel) {
      compactMapLabel = `Map updated ${releaseMonthLabel} · Imagery ${captureMonthLabel}${resTag}`;
    } else if (captureMonthLabel) {
      compactMapLabel = `Map updated ${captureMonthLabel}${resTag} · Esri Vivid`;
    } else {
      compactMapLabel = 'Esri World Imagery Latest · Live Basemap';
    }
  } else if (provider === 'esri_clarity') {
    compactMapLabel = captureMonthLabel
      ? `Esri Clarity HD Orthophoto · Area ref ${captureMonthLabel}${resTag}`
      : 'Esri Clarity HD · High-Sharpness Archive';
  } else if (provider === 'google_hybrid') {
    compactMapLabel = captureMonthLabel
      ? `Google Hybrid 2× HD · Latest tiles (Area ref ${captureMonthLabel})`
      : 'Google Hybrid 2× HD · Latest tile stream';
  } else if (provider === 'nasa_gibs') {
    compactMapLabel = captureMonthLabel
      ? `NASA GIBS TrueColor + Esri HD (${captureMonthLabel}${resTag})`
      : 'NASA GIBS Earthdata Satellite + HD Roof Stream';
  } else {
    compactMapLabel = captureMonthLabel
      ? `Google Sat 2× HD · Latest tiles (Area ref ${captureMonthLabel})`
      : 'Google Sat 2× HD · Latest tile stream';
  }

  const result: ImageryMetadataResult = {
    captureDateIso,
    captureMonthLabel,
    releaseMonthLabel,
    resolutionM,
    sourceName,
    sensorName,
    compactMapLabel,
  };
  imageryMetadataCache.set(cacheKey, { ts: Date.now(), data: result });
  return result;
}

async function handleMapImageryMetadata(req: express.Request, res: express.Response) {
  const lat = Number(req.query.lat);
  const lon = Number(req.query.lon);
  const provider = String(req.query.provider || 'esri_latest');
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || lat < -85 || lat > 85 || lon < -180 || lon > 180) {
    res.status(400).json({ ok: false, error: 'Invalid coordinates.' });
    return;
  }
  const meta = await fetchArcgisImageryMetadata(lat, lon, provider);
  res.json({ ok: true, provider, ...meta });
}

interface NasaPowerClimatePayload {
  latitude: number;
  longitude: number;
  source: 'nasa_power_live' | 'clear_sky_fallback';
  fetchedAtIso: string;
  annualGhiKwhM2: number;
  annualDniKwhM2: number;
  annualDhiKwhM2: number;
  avgTempC: number;
  avgWindMs: number;
  monthlyGhiDailyKwhM2: number[];
  monthlyDniDailyKwhM2: number[];
  monthlyDhiDailyKwhM2: number[];
  monthlyTempC: number[];
  monthlyWindMs: number[];
  label: string;
}

const nasaPowerCache = new Map<string, { ts: number; data: NasaPowerClimatePayload }>();
const NASA_MONTH_KEYS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'] as const;
const NASA_DAYS_PER_MONTH = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

function buildFallbackNasaClimate(lat: number, lon: number): NasaPowerClimatePayload {
  const absLat = Math.abs(lat);
  const baseGhi = Math.max(2.8, Math.min(6.3, 6.15 - absLat * 0.055));
  const isNorth = lat >= 0;
  const monthlyGhi = NASA_DAYS_PER_MONTH.map((_, m) => {
    const seasonal = Math.cos(((m - (isNorth ? 4.5 : 10.5)) / 12) * 2 * Math.PI);
    return Number(Math.max(1.8, baseGhi + seasonal * Math.min(1.6, 0.35 + absLat * 0.032)).toFixed(2));
  });
  const monthlyDni = monthlyGhi.map((g) => Number((g * 0.88).toFixed(2)));
  const monthlyDhi = monthlyGhi.map((g) => Number((g * 0.32).toFixed(2)));
  const monthlyTemp = NASA_DAYS_PER_MONTH.map((_, m) => {
    const seasonal = Math.cos(((m - (isNorth ? 5.5 : 11.5)) / 12) * 2 * Math.PI);
    const meanT = Math.max(8, 30 - absLat * 0.35);
    return Number((meanT + seasonal * 6.5).toFixed(1));
  });
  const monthlyWind = NASA_DAYS_PER_MONTH.map(() => 2.6);
  const annualGhi = Math.round(monthlyGhi.reduce((acc, v, i) => acc + v * NASA_DAYS_PER_MONTH[i], 0));
  const annualDni = Math.round(monthlyDni.reduce((acc, v, i) => acc + v * NASA_DAYS_PER_MONTH[i], 0));
  const annualDhi = Math.round(monthlyDhi.reduce((acc, v, i) => acc + v * NASA_DAYS_PER_MONTH[i], 0));
  const avgTemp = Number((monthlyTemp.reduce((a, b) => a + b, 0) / 12).toFixed(1));
  return {
    latitude: Number(lat.toFixed(4)),
    longitude: Number(lon.toFixed(4)),
    source: 'clear_sky_fallback',
    fetchedAtIso: new Date().toISOString(),
    annualGhiKwhM2: annualGhi,
    annualDniKwhM2: annualDni,
    annualDhiKwhM2: annualDhi,
    avgTempC: avgTemp,
    avgWindMs: 2.6,
    monthlyGhiDailyKwhM2: monthlyGhi,
    monthlyDniDailyKwhM2: monthlyDni,
    monthlyDhiDailyKwhM2: monthlyDhi,
    monthlyTempC: monthlyTemp,
    monthlyWindMs: monthlyWind,
    label: `Solar Clear-Sky · GHI ${annualGhi} kWh/m²/yr`,
  };
}

async function handleNasaPowerSolarLookup(req: express.Request, res: express.Response) {
  const lat = Number(req.query.lat);
  const lon = Number(req.query.lon);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || lat < -85 || lat > 85 || lon < -180 || lon > 180) {
    res.status(400).json({ ok: false, error: 'Invalid latitude or longitude.' });
    return;
  }

  const cacheKey = `${lat.toFixed(2)},${lon.toFixed(2)}`;
  const cached = nasaPowerCache.get(cacheKey);
  if (cached && Date.now() - cached.ts < 12 * 3600 * 1000) {
    res.json({ ok: true, profile: cached.data });
    return;
  }

  const fallback = buildFallbackNasaClimate(lat, lon);
  try {
    const url =
      `https://power.larc.nasa.gov/api/temporal/climatology/point` +
      `?parameters=ALLSKY_SFC_SW_DWN,ALLSKY_SFC_SW_DNI,ALLSKY_SFC_SW_DIFF,T2M,WS10M` +
      `&community=RE&longitude=${lon.toFixed(4)}&latitude=${lat.toFixed(4)}&format=JSON`;
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 8500);
    const resp = await fetch(url, {
      signal: controller.signal,
      headers: { Accept: 'application/json', 'User-Agent': 'SolarCadStudio/1.0' },
    });
    clearTimeout(timeoutId);

    if (!resp.ok) {
      nasaPowerCache.set(cacheKey, { ts: Date.now(), data: fallback });
      res.json({ ok: true, profile: fallback });
      return;
    }

    const json = (await resp.json()) as {
      properties?: {
        parameter?: Record<string, Record<string, number>>;
      };
    };
    const params = json.properties?.parameter;
    if (!params?.ALLSKY_SFC_SW_DWN) {
      nasaPowerCache.set(cacheKey, { ts: Date.now(), data: fallback });
      res.json({ ok: true, profile: fallback });
      return;
    }

    const readSeries = (key: string, fb: number[], decimals = 2): number[] => {
      const rec = params[key];
      if (!rec) return fb;
      return NASA_MONTH_KEYS.map((mk, i) => {
        const val = Number(rec[mk]);
        if (!Number.isFinite(val) || val < -100) return fb[i];
        return Number(val.toFixed(decimals));
      });
    };

    const monthlyGhi = readSeries('ALLSKY_SFC_SW_DWN', fallback.monthlyGhiDailyKwhM2, 2);
    const monthlyDni = readSeries('ALLSKY_SFC_SW_DNI', fallback.monthlyDniDailyKwhM2, 2);
    const monthlyDhi = readSeries('ALLSKY_SFC_SW_DIFF', fallback.monthlyDhiDailyKwhM2, 2);
    const monthlyTemp = readSeries('T2M', fallback.monthlyTempC, 1);
    const monthlyWind = readSeries('WS10M', fallback.monthlyWindMs, 1);

    const annualGhi = Math.round(monthlyGhi.reduce((acc, v, i) => acc + v * NASA_DAYS_PER_MONTH[i], 0));
    const annualDni = Math.round(monthlyDni.reduce((acc, v, i) => acc + v * NASA_DAYS_PER_MONTH[i], 0));
    const annualDhi = Math.round(monthlyDhi.reduce((acc, v, i) => acc + v * NASA_DAYS_PER_MONTH[i], 0));
    const avgTempC = Number((monthlyTemp.reduce((a, b) => a + b, 0) / 12).toFixed(1));
    const avgWindMs = Number((monthlyWind.reduce((a, b) => a + b, 0) / 12).toFixed(1));

    const profile: NasaPowerClimatePayload = {
      latitude: Number(lat.toFixed(4)),
      longitude: Number(lon.toFixed(4)),
      source: 'nasa_power_live',
      fetchedAtIso: new Date().toISOString(),
      annualGhiKwhM2: annualGhi,
      annualDniKwhM2: annualDni,
      annualDhiKwhM2: annualDhi,
      avgTempC,
      avgWindMs,
      monthlyGhiDailyKwhM2: monthlyGhi,
      monthlyDniDailyKwhM2: monthlyDni,
      monthlyDhiDailyKwhM2: monthlyDhi,
      monthlyTempC: monthlyTemp,
      monthlyWindMs: monthlyWind,
      label: `NASA POWER Live · GHI ${annualGhi} kWh/m²/yr · ${avgTempC}°C`,
    };
    nasaPowerCache.set(cacheKey, { ts: Date.now(), data: profile });
    res.json({ ok: true, profile });
  } catch {
    nasaPowerCache.set(cacheKey, { ts: Date.now(), data: fallback });
    res.json({ ok: true, profile: fallback });
  }
}

interface OsmElement {
  type: 'node' | 'way' | 'relation';
  id: number;
  lat?: number;
  lon?: number;
  nodes?: number[];
  tags?: Record<string, string>;
}

async function handleOsmBuildingsLookup(req: express.Request, res: express.Response) {
  const lat = Number(req.query.lat);
  const lon = Number(req.query.lon);
  const rawRadius = Number(req.query.radius || 95);
  const radius = Math.max(30, Math.min(150, Number.isFinite(rawRadius) ? Math.round(rawRadius) : 95));

  if (!Number.isFinite(lat) || !Number.isFinite(lon) || lat < -85 || lat > 85 || lon < -180 || lon > 180) {
    res.status(400).json({ ok: false, error: 'Invalid latitude or longitude.' });
    return;
  }

  // Compute geographic bounding box around (lat, lon) for radius in meters
  const dLat = radius / 111320;
  const cosLat = Math.max(0.15, Math.cos((lat * Math.PI) / 180));
  const dLon = radius / (111320 * cosLat);
  const minLon = (lon - dLon).toFixed(6);
  const minLat = (lat - dLat).toFixed(6);
  const maxLon = (lon + dLon).toFixed(6);
  const maxLat = (lat + dLat).toFixed(6);

  const osmMapUrl = `https://api.openstreetmap.org/api/0.6/map.json?bbox=${minLon},${minLat},${maxLon},${maxLat}`;
  const overpassQuery = `[out:json][timeout:10];(way["building"](around:${radius},${lat.toFixed(6)},${lon.toFixed(6)}););out body;>;out skel qt;`;

  let payload: { elements?: OsmElement[] } | null = null;
  let usedMirror = '';

  // Primary: Official OpenStreetMap v0.6 map.json REST endpoint (fast, no Overpass 406/504 congestion)
  try {
    const resp = await fetch(osmMapUrl, {
      method: 'GET',
      signal: AbortSignal.timeout(9000),
      headers: {
        Accept: 'application/json',
        'User-Agent': 'SolarSitePlanner/1.0 (https://localhost)',
      },
    });
    if (resp.ok) {
      const json = (await resp.json()) as { elements?: OsmElement[] };
      if (json && Array.isArray(json.elements)) {
        payload = json;
        usedMirror = 'api.openstreetmap.org/api/0.6/map.json';
      }
    }
  } catch {
    // Fallback to Overpass mirrors below
  }

  if (!payload) {
    const mirrors = [
      'https://overpass-api.de/api/interpreter',
      'https://overpass.kumi.systems/api/interpreter',
    ];
    for (const endpoint of mirrors) {
      try {
        const resp = await fetch(endpoint, {
          method: 'POST',
          signal: AbortSignal.timeout(8000),
          headers: {
            'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
            Accept: 'application/json, */*',
            'User-Agent': 'SolarSitePlanner/1.0',
          },
          body: `data=${encodeURIComponent(overpassQuery)}`,
        });
        if (!resp.ok) continue;
        const json = (await resp.json()) as { elements?: OsmElement[] };
        if (json && Array.isArray(json.elements)) {
          payload = json;
          usedMirror = endpoint;
          break;
        }
      } catch {
        // Try next Overpass mirror
      }
    }
  }

  if (!payload || !Array.isArray(payload.elements)) {
    res.json({
      ok: false,
      buildings: [],
      count: 0,
      message: 'OpenStreetMap building database temporarily busy — trace roof corners directly or retry.',
    });
    return;
  }

  const nodeMap = new Map<number, [number, number]>();
  for (const el of payload.elements) {
    if (el.type === 'node' && typeof el.lat === 'number' && typeof el.lon === 'number') {
      nodeMap.set(el.id, [el.lat, el.lon]);
    }
  }

  const parseHeightM = (tags?: Record<string, string>): number => {
    if (!tags) return 6.4;
    const rawH = tags.height || tags['building:height'] || '';
    const numH = parseFloat(String(rawH).replace(/[^0-9.]/g, ''));
    if (Number.isFinite(numH) && numH >= 2.2 && numH <= 180) {
      return Number(numH.toFixed(1));
    }
    const levels = parseFloat(String(tags['building:levels'] || ''));
    if (Number.isFinite(levels) && levels >= 1 && levels <= 60) {
      return Number((levels * 3.1 + 0.6).toFixed(1));
    }
    return 6.4;
  };

  const buildings = payload.elements
    .filter(
      (el) =>
        el.type === 'way' &&
        Boolean(el.tags?.building) &&
        el.tags?.building !== 'no' &&
        Array.isArray(el.nodes) &&
        el.nodes.length >= 3
    )
    .map((way) => {
      const coords: Array<[number, number]> = [];
      for (const nodeId of way.nodes || []) {
        const pt = nodeMap.get(nodeId);
        if (pt) coords.push(pt);
      }
      if (coords.length >= 4) {
        const first = coords[0];
        const last = coords[coords.length - 1];
        if (Math.abs(first[0] - last[0]) < 1e-7 && Math.abs(first[1] - last[1]) < 1e-7) {
          coords.pop();
        }
      }
      if (coords.length < 3) return null;
      const tags = way.tags || {};
      const bType = tags.building && tags.building !== 'yes' ? tags.building : '';
      const rawName = tags.name || tags['addr:housename'] || (bType ? `${bType.replace(/_/g, ' ')}` : '');
      return {
        osmId: way.id,
        name: rawName || `OSM Building #${way.id % 10000}`,
        buildingType: bType || 'building',
        heightM: parseHeightM(tags),
        levels: Number(tags['building:levels']) || undefined,
        roofShape: tags['roof:shape'] || 'flat',
        nodesLatLon: coords,
      };
    })
    .filter((b): b is NonNullable<typeof b> => b !== null)
    .slice(0, 32);

  res.json({
    ok: true,
    count: buildings.length,
    sourceMirror: usedMirror,
    buildings,
  });
}

function getServerGeminiClient(): GoogleGenAI | null {
  const apiKey = (process.env.GEMINI_API_KEY || '').trim();
  if (!apiKey) return null;
  return new GoogleGenAI({
    apiKey,
    httpOptions: {
      headers: {
        'User-Agent': 'aistudio-build',
      },
    },
  });
}

function serverLatLonToTileFrac(lat: number, lon: number, z: number) {
  const n = Math.pow(2, z);
  const clampedLat = Math.max(-85, Math.min(85, lat));
  const latRad = (clampedLat * Math.PI) / 180;
  const xExact = ((lon + 180) / 360) * n;
  const yExact = ((1 - Math.log(Math.tan(latRad) + 1 / Math.cos(latRad)) / Math.PI) / 2) * n;
  const tx = Math.max(0, Math.min(n - 1, Math.floor(xExact)));
  const ty = Math.max(0, Math.min(n - 1, Math.floor(yExact)));
  return {
    tx,
    ty,
    fracX: xExact - tx,
    fracY: yExact - ty,
  };
}

function serverTileFracToLatLon(txFloat: number, tyFloat: number, z: number): [number, number] {
  const n = Math.pow(2, z);
  const lon = (txFloat / n) * 360 - 180;
  const nRad = Math.PI - (2 * Math.PI * tyFloat) / n;
  const lat = (180 / Math.PI) * Math.atan(0.5 * (Math.exp(nRad) - Math.exp(-nRad)));
  return [lat, lon];
}

function serverLatLonToENU(
  originLat: number,
  originLon: number,
  lat: number,
  lon: number
): { x: number; y: number } {
  const latRad = (originLat * Math.PI) / 180;
  const metersPerDegLat = 111320;
  const metersPerDegLon = 111320 * Math.max(0.15, Math.cos(latRad));
  return {
    x: (lon - originLon) * metersPerDegLon,
    y: (lat - originLat) * metersPerDegLat,
  };
}

function serverIsPointInPolygon(
  px: number,
  py: number,
  poly: Array<{ x: number; y: number }>
): boolean {
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const xi = poly[i].x;
    const yi = poly[i].y;
    const xj = poly[j].x;
    const yj = poly[j].y;
    const intersect =
      yi > py !== yj > py && px < ((xj - xi) * (py - yi)) / (yj - yi + 1e-12) + xi;
    if (intersect) inside = !inside;
  }
  return inside;
}

function serverEnuToLatLon(
  originLat: number,
  originLon: number,
  xEastM: number,
  yNorthM: number
): [number, number] {
  const latRad = (originLat * Math.PI) / 180;
  const metersPerDegLat = 111320;
  const metersPerDegLon = 111320 * Math.max(0.15, Math.cos(latRad));
  return [originLat + yNorthM / metersPerDegLat, originLon + xEastM / metersPerDegLon];
}

function serverPolygonArea(poly: Array<{ x: number; y: number }>): number {
  let area2 = 0;
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i];
    const b = poly[(i + 1) % poly.length];
    area2 += a.x * b.y - b.x * a.y;
  }
  return Math.abs(area2) * 0.5;
}

function serverDistPointToPolygonEdges(
  px: number,
  py: number,
  poly: Array<{ x: number; y: number }>
): number {
  let minDist = Infinity;
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i];
    const b = poly[(i + 1) % poly.length];
    const abx = b.x - a.x;
    const aby = b.y - a.y;
    const len2 = abx * abx + aby * aby;
    const t = len2 > 1e-8 ? Math.max(0, Math.min(1, ((px - a.x) * abx + (py - a.y) * aby) / len2)) : 0;
    const projX = a.x + t * abx;
    const projY = a.y + t * aby;
    const d = Math.hypot(px - projX, py - projY);
    if (d < minDist) minDist = d;
  }
  return minDist;
}

function serverSegmentsIntersect(
  a: { x: number; y: number },
  b: { x: number; y: number },
  c: { x: number; y: number },
  d: { x: number; y: number }
): boolean {
  const orient = (
    p: { x: number; y: number },
    q: { x: number; y: number },
    r: { x: number; y: number }
  ) => (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
  const onSeg = (
    p: { x: number; y: number },
    q: { x: number; y: number },
    r: { x: number; y: number }
  ) =>
    Math.min(p.x, r.x) - 1e-6 <= q.x &&
    q.x <= Math.max(p.x, r.x) + 1e-6 &&
    Math.min(p.y, r.y) - 1e-6 <= q.y &&
    q.y <= Math.max(p.y, r.y) + 1e-6;
  const o1 = orient(a, b, c);
  const o2 = orient(a, b, d);
  const o3 = orient(c, d, a);
  const o4 = orient(c, d, b);
  if (((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) && ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0))) {
    return true;
  }
  if (Math.abs(o1) < 1e-9 && onSeg(a, c, b)) return true;
  if (Math.abs(o2) < 1e-9 && onSeg(a, d, b)) return true;
  if (Math.abs(o3) < 1e-9 && onSeg(c, a, d)) return true;
  if (Math.abs(o4) < 1e-9 && onSeg(c, b, d)) return true;
  return false;
}

function serverPolygonToPolygonDistance(
  polyA: Array<{ x: number; y: number }>,
  polyB: Array<{ x: number; y: number }>
): number {
  if (polyA.length < 3 || polyB.length < 3) return Infinity;
  for (const p of polyA) {
    if (serverIsPointInPolygon(p.x, p.y, polyB)) return 0;
  }
  for (const p of polyB) {
    if (serverIsPointInPolygon(p.x, p.y, polyA)) return 0;
  }
  for (let i = 0; i < polyA.length; i++) {
    const a1 = polyA[i];
    const a2 = polyA[(i + 1) % polyA.length];
    for (let j = 0; j < polyB.length; j++) {
      const b1 = polyB[j];
      const b2 = polyB[(j + 1) % polyB.length];
      if (serverSegmentsIntersect(a1, a2, b1, b2)) return 0;
    }
  }
  let minD = Infinity;
  for (const p of polyA) {
    const d = serverDistPointToPolygonEdges(p.x, p.y, polyB);
    if (d < minD) minD = d;
  }
  for (const p of polyB) {
    const d = serverDistPointToPolygonEdges(p.x, p.y, polyA);
    if (d < minD) minD = d;
  }
  return minD;
}

async function handleAutoDetectRoof(req: express.Request, res: express.Response) {
  const lat = Number(req.body?.lat);
  const lon = Number(req.body?.lon);
  const hostHeightM = Number(req.body?.hostHeightM || 6.0);
  const imageryProvider = String(req.body?.imageryProvider || 'esri_latest');
  const rawCropBase64 =
    typeof req.body?.centeredCropBase64 === 'string' && req.body.centeredCropBase64.length <= 3_800_000
      ? req.body.centeredCropBase64.trim()
      : '';
  const rawAnnotatedBase64 =
    typeof req.body?.annotatedCropBase64 === 'string' &&
    req.body.annotatedCropBase64.length <= 3_800_000
      ? req.body.annotatedCropBase64.trim()
      : '';
  const rawCropMime =
    typeof req.body?.centeredCropMimeType === 'string' &&
    /^image\/(jpeg|png|webp)$/.test(req.body.centeredCropMimeType)
      ? req.body.centeredCropMimeType
      : 'image/jpeg';
  const rawBounds = req.body?.cropBoundsENU as
    | { minX?: number; maxX?: number; minY?: number; maxY?: number }
    | undefined;
  const hasValidCenteredCrop =
    rawCropBase64.length > 200 &&
    rawBounds &&
    Number.isFinite(Number(rawBounds.minX)) &&
    Number.isFinite(Number(rawBounds.maxX)) &&
    Number.isFinite(Number(rawBounds.minY)) &&
    Number.isFinite(Number(rawBounds.maxY)) &&
    Number(rawBounds.maxX) - Number(rawBounds.minX) >= 8 &&
    Number(rawBounds.maxY) - Number(rawBounds.minY) >= 8 &&
    Number(rawBounds.maxX) - Number(rawBounds.minX) <= 220 &&
    Number(rawBounds.maxY) - Number(rawBounds.minY) <= 220;

  if (
    !Number.isFinite(lat) ||
    !Number.isFinite(lon) ||
    lat < -85 ||
    lat > 85 ||
    lon < -180 ||
    lon > 180
  ) {
    res.status(400).json({ ok: false, error: 'Invalid latitude or longitude.' });
    return;
  }

  // Fallback single-tile geometry if browser didn't send centered HD crop
  const z20 = serverLatLonToTileFrac(lat, lon, 20);
  const useZoom =
    imageryProvider === 'esri_latest' || imageryProvider === 'esri_clarity'
      ? 19
      : z20.fracX >= 0.24 && z20.fracX <= 0.76 && z20.fracY >= 0.24 && z20.fracY <= 0.76
      ? 20
      : 19;
  const tilePos = useZoom === 20 ? z20 : serverLatLonToTileFrac(lat, lon, 19);
  const [nwLat, nwLon] = serverTileFracToLatLon(tilePos.tx, tilePos.ty, useZoom);
  const [seLat, seLon] = serverTileFracToLatLon(tilePos.tx + 1, tilePos.ty + 1, useZoom);
  const nwENU = serverLatLonToENU(lat, lon, nwLat, nwLon);
  const seENU = serverLatLonToENU(lat, lon, seLat, seLon);

  const imageBoundsENU = hasValidCenteredCrop
    ? {
        minX: Number(rawBounds!.minX),
        maxX: Number(rawBounds!.maxX),
        minY: Number(rawBounds!.minY),
        maxY: Number(rawBounds!.maxY),
      }
    : {
        minX: Math.min(nwENU.x, seENU.x),
        maxX: Math.max(nwENU.x, seENU.x),
        minY: Math.min(nwENU.y, seENU.y),
        maxY: Math.max(nwENU.y, seENU.y),
      };

  const imgWidthM = Math.max(10, imageBoundsENU.maxX - imageBoundsENU.minX);
  const imgHeightM = Math.max(10, imageBoundsENU.maxY - imageBoundsENU.minY);
  const targetNormX = hasValidCenteredCrop
    ? Math.round(((0 - imageBoundsENU.minX) / imgWidthM) * 1000)
    : Math.round(tilePos.fracX * 1000);
  const targetNormY = hasValidCenteredCrop
    ? Math.round(((imageBoundsENU.maxY - 0) / imgHeightM) * 1000)
    : Math.round(tilePos.fracY * 1000);

  const normToEnu = (xNorm: number, yNorm: number): { x: number; y: number } => {
    const x = imageBoundsENU.minX + (xNorm / 1000) * imgWidthM;
    const y = imageBoundsENU.maxY - (yNorm / 1000) * imgHeightM;
    return { x, y };
  };

  const enuToNorm = (x: number, y: number): { xNorm: number; yNorm: number } => ({
    xNorm: Math.round(((x - imageBoundsENU.minX) / imgWidthM) * 1000),
    yNorm: Math.round(((imageBoundsENU.maxY - y) / imgHeightM) * 1000),
  });

  // 2. Run OpenStreetMap building lookup, imagery metadata lookup, AND fallback satellite tile fetch in parallel
  const dLat = 75 / 111320;
  const cosLat = Math.max(0.15, Math.cos((lat * Math.PI) / 180));
  const dLon = 75 / (111320 * cosLat);
  const osmUrl = `https://api.openstreetmap.org/api/0.6/map.json?bbox=${(lon - dLon).toFixed(
    6
  )},${(lat - dLat).toFixed(6)},${(lon + dLon).toFixed(6)},${(lat + dLat).toFixed(6)}`;

  const fetchOsmTask = (async () => {
    let elements: OsmElement[] = [];
    try {
      const resp = await fetch(osmUrl, {
        method: 'GET',
        signal: AbortSignal.timeout(7000),
        headers: {
          Accept: 'application/json',
          'User-Agent': 'SolarSitePlanner/1.0 (https://localhost)',
        },
      });
      if (resp.ok) {
        const json = (await resp.json()) as { elements?: OsmElement[] };
        if (Array.isArray(json.elements)) {
          elements = json.elements;
        }
      }
    } catch {
      // Fallback to Overpass mirrors below
    }

    if (elements.length === 0) {
      const overpassQuery = `[out:json][timeout:8];(way["building"](around:75,${lat.toFixed(
        6
      )},${lon.toFixed(6)});node["man_made"~"storage_tank|water_tower|chimney"](around:38,${lat.toFixed(
        6
      )},${lon.toFixed(6)}););out body;>;out skel qt;`;
      const overpassMirrors = [
        'https://overpass-api.de/api/interpreter',
        'https://overpass.kumi.systems/api/interpreter',
      ];
      for (const mirror of overpassMirrors) {
        try {
          const resp = await fetch(mirror, {
            method: 'POST',
            signal: AbortSignal.timeout(7000),
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
              Accept: 'application/json, */*',
              'User-Agent': 'SolarSitePlanner/1.0',
            },
            body: `data=${encodeURIComponent(overpassQuery)}`,
          });
          if (resp.ok) {
            const json = (await resp.json()) as { elements?: OsmElement[] };
            if (Array.isArray(json.elements) && json.elements.length > 0) {
              elements = json.elements;
              break;
            }
          }
        } catch {
          // Try next Overpass mirror
        }
      }
    }

    const nodeMap = new Map<number, [number, number]>();
    for (const el of elements) {
      if (el.type === 'node' && typeof el.lat === 'number' && typeof el.lon === 'number') {
        nodeMap.set(el.id, [el.lat, el.lon]);
      }
    }

    const buildingWays = elements
      .filter(
        (el) =>
          el.type === 'way' &&
          Boolean(el.tags?.building) &&
          el.tags?.building !== 'no' &&
          Array.isArray(el.nodes) &&
          el.nodes.length >= 3
      )
      .map((way) => {
        const coords: Array<[number, number]> = [];
        for (const nid of way.nodes || []) {
          const pt = nodeMap.get(nid);
          if (pt) coords.push(pt);
        }
        if (coords.length >= 4) {
          const f = coords[0];
          const l = coords[coords.length - 1];
          if (Math.abs(f[0] - l[0]) < 1e-7 && Math.abs(f[1] - l[1]) < 1e-7) {
            coords.pop();
          }
        }
        if (coords.length < 3) return null;
        const enu = coords.map(([lt, ln]) => serverLatLonToENU(lat, lon, lt, ln));
        const areaSqM = serverPolygonArea(enu);
        if (areaSqM < 6) return null;
        const cx = enu.reduce((s, p) => s + p.x, 0) / enu.length;
        const cy = enu.reduce((s, p) => s + p.y, 0) / enu.length;
        const distCentroid = Math.hypot(cx, cy);
        const distEdge = serverDistPointToPolygonEdges(0, 0, enu);
        const contains = serverIsPointInPolygon(0, 0, enu);
        const tags = way.tags || {};
        const rawH = tags.height || tags['building:height'] || '';
        const numH = parseFloat(String(rawH).replace(/[^0-9.]/g, ''));
        const lvls = parseFloat(String(tags['building:levels'] || ''));
        const heightM =
          Number.isFinite(numH) && numH >= 2.2 && numH <= 180
            ? Number(numH.toFixed(1))
            : Number.isFinite(lvls) && lvls >= 1 && lvls <= 60
            ? Number((lvls * 3.1 + 0.6).toFixed(1))
            : Number(Math.max(3, hostHeightM || 6.0).toFixed(1));
        const roofRaw = (tags['roof:shape'] || 'flat').toLowerCase();
        const roofStructureType: 'rcc_flat' | 'gabled' | 'shed_slope' =
          roofRaw === 'gabled' || roofRaw === 'hipped' || roofRaw === 'pyramidal'
            ? 'gabled'
            : roofRaw === 'skillion' || roofRaw === 'shed'
            ? 'shed_slope'
            : 'rcc_flat';

        return {
          osmId: way.id,
          name: tags.name || tags['addr:housename'] || `Building #${way.id % 10000}`,
          coords,
          enu,
          cx,
          cy,
          areaSqM,
          distCentroid,
          distEdge,
          contains,
          heightM,
          roofStructureType,
        };
      })
      .filter((b): b is NonNullable<typeof b> => b !== null);

    // High-accuracy host selection:
    // 1) If pin is inside one or more polygons, choose the SMALLEST containing building (ignores outer compound walls).
    // 2) Otherwise choose the building whose nearest wall edge is within 5.5m (far more accurate than centroid!).
    // 3) If GPS drifted onto a narrow residential road (6–14m from wall), snap to the closest adjacent building roof.
    const containing = buildingWays
      .filter((b) => b.contains)
      .sort((a, b) => a.areaSqM - b.areaSqM);
    let host = containing[0] || null;
    if (!host) {
      const nearestByEdge = buildingWays
        .filter((b) => b.distEdge <= 5.5)
        .sort((a, b) => a.distEdge - b.distEdge)[0];
      if (nearestByEdge) host = nearestByEdge;
    }
    if (!host) {
      const nearestAcrossRoad = buildingWays
        .filter((b) => b.distEdge <= 14.0 && b.areaSqM >= 16)
        .sort((a, b) => a.distEdge - b.distEdge)[0];
      if (nearestAcrossRoad) host = nearestAcrossRoad;
    }

    const osmObstacles: Array<{
      id: string;
      name: string;
      category: 'Water Tank' | 'Building' | 'Parapet' | 'Tree' | 'Pole' | 'Custom';
      shape: 'box' | 'cylinder' | 'wall';
      offsetX: number;
      offsetY: number;
      widthM: number;
      depthM: number;
      heightM: number;
      confidence: 'high' | 'medium';
      source: 'osm';
    }> = [];

    for (const el of elements) {
      if (el.type === 'node' && typeof el.lat === 'number' && typeof el.lon === 'number' && el.tags) {
        const mm = (el.tags.man_made || '').toLowerCase();
        if (mm === 'storage_tank' || mm === 'water_tower' || mm === 'chimney') {
          const enu = serverLatLonToENU(lat, lon, el.lat, el.lon);
          if (Math.hypot(enu.x, enu.y) <= 22) {
            const isTank = mm === 'storage_tank' || mm === 'water_tower';
            osmObstacles.push({
              id: `auto-osm-obs-${el.id}`,
              name: isTank ? 'Water Tank (OSM)' : 'Chimney / Vent (OSM)',
              category: isTank ? 'Water Tank' : 'Pole',
              shape: 'cylinder',
              offsetX: Number(enu.x.toFixed(2)),
              offsetY: Number(enu.y.toFixed(2)),
              widthM: isTank ? 1.8 : 0.8,
              depthM: isTank ? 1.8 : 0.8,
              heightM: isTank ? 1.6 : 1.8,
              confidence: 'high',
              source: 'osm',
            });
          }
        }
      }
    }

    return {
      host,
      buildingWays,
      neighborBuildingsCount: Math.max(0, buildingWays.length - (host ? 1 : 0)),
      osmObstacles,
    };
  })();

  const fetchSatelliteTileTask = (async () => {
    if (hasValidCenteredCrop) {
      return {
        mimeType: rawCropMime,
        base64: rawCropBase64,
        annotatedBase64: rawAnnotatedBase64.length > 200 ? rawAnnotatedBase64 : undefined,
        label: String(req.body?.imagerySourceLabel || 'Centered HD 2× Satellite'),
      };
    }

    const preferredUrls =
      imageryProvider === 'esri_latest'
        ? [
            {
              url: `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${Math.min(19, useZoom)}/${tilePos.ty}/${tilePos.tx}`,
              label: `Esri World Imagery Latest (Z${Math.min(19, useZoom)})`,
            },
            {
              url: `https://mt1.google.com/vt/lyrs=s&x=${tilePos.tx}&y=${tilePos.ty}&z=${useZoom}&scale=2`,
              label: `Google Satellite 2× HD (Z${useZoom})`,
            },
          ]
        : imageryProvider === 'esri_clarity'
        ? [
            {
              url: `https://clarity.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/${Math.min(19, useZoom)}/${tilePos.ty}/${tilePos.tx}`,
              label: `Esri World Imagery Clarity HD (Z${Math.min(19, useZoom)})`,
            },
            {
              url: `https://mt1.google.com/vt/lyrs=s&x=${tilePos.tx}&y=${tilePos.ty}&z=${useZoom}&scale=2`,
              label: `Google Satellite 2× HD (Z${useZoom})`,
            },
          ]
        : [
            {
              url: `https://mt1.google.com/vt/lyrs=s&x=${tilePos.tx}&y=${tilePos.ty}&z=${useZoom}&scale=2`,
              label: `Google Satellite 2× HD (Z${useZoom})`,
            },
            {
              url: `https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/${Math.min(19, useZoom)}/${tilePos.ty}/${tilePos.tx}`,
              label: `Esri World Imagery Latest (Z${Math.min(19, useZoom)})`,
            },
          ];

    for (const item of preferredUrls) {
      try {
        const resp = await fetch(item.url, {
          method: 'GET',
          signal: AbortSignal.timeout(7000),
          headers: {
            'User-Agent': BROWSER_HEADERS['User-Agent'],
            Accept: 'image/jpeg,image/png,image/webp,*/*;q=0.8',
          },
        });
        if (!resp.ok) continue;
        const ct = resp.headers.get('content-type') || 'image/jpeg';
        if (!ct.startsWith('image/')) continue;
        const buf = Buffer.from(await resp.arrayBuffer());
        if (buf.byteLength >= 512) {
          return {
            mimeType: ct.split(';')[0],
            base64: buf.toString('base64'),
            annotatedBase64: undefined,
            label: item.label,
          };
        }
      } catch {
        // Try next high-res imagery provider
      }
    }
    return null;
  })();

  const [osmResult, satTile, imageryMeta] = await Promise.all([
    fetchOsmTask,
    fetchSatelliteTileTask,
    fetchArcgisImageryMetadata(lat, lon, imageryProvider),
  ]);

  let visionCornersENU: Array<{ x: number; y: number }> | undefined;
  let visionCornersLatLon: Array<[number, number]> | undefined;
  let visionRoofType: 'rcc_flat' | 'gabled' | 'shed_slope' | undefined;
  let visionBuildingHeightM: number | undefined;
  let visionConfidence = 0;
  let visionWarning: string | undefined;
  let visionModelUsed: string | undefined;
  let visionUpperRoofLatLon: Array<[number, number]> | undefined;
  let visionUpperRoofHeightDeltaM: number | undefined;
  let visionDoubleStructureSuggestion:
    | {
        recommended: boolean;
        structureType: 'standard_low_tilt' | 'elevated_double_structure' | 'split_two_level';
        southLegFt: number;
        northLegFt: number;
        reason: string;
      }
    | undefined;
  const visionObstacles: Array<{
    id: string;
    name: string;
    category: 'Water Tank' | 'Building' | 'Parapet' | 'Tree' | 'Pole' | 'Custom';
    shape: 'box' | 'cylinder' | 'wall';
    offsetX: number;
    offsetY: number;
    widthM: number;
    depthM: number;
    heightM: number;
    confidence: 'high' | 'medium';
    source: 'vision';
  }> = [];

  const ai = getServerGeminiClient();
  if (!ai) {
    visionWarning = 'Satellite AI vision unavailable (no GEMINI_API_KEY configured).';
  } else if (!satTile) {
    visionWarning = 'High-resolution satellite tile could not be downloaded for vision inspection.';
  } else {
    const osmHintText =
      osmResult.host && osmResult.host.enu.length >= 3
        ? `OpenStreetMap reference hint for the nearest mapped building (may be shifted by 1–4m relative to latest satellite imagery): ${JSON.stringify(
            osmResult.host.enu.slice(0, 8).map((p) => enuToNorm(p.x, p.y))
          )}. Use the VISIBLE roof edges in the satellite image as ground truth.`
        : 'No OpenStreetMap footprint exists for this exact building — trace directly from the high-resolution satellite image.';

    const prompt = [
      `You are a senior photogrammetry & solar rooftop CAD surveyor performing sub-meter roof boundary extraction.`,
      satTile.annotatedBase64
        ? `You are given TWO aligned images of the exact same roof area (${imgWidthM.toFixed(1)}m West-East × ${imgHeightM.toFixed(1)}m North-South): Image 1 is the clean unobstructed HD satellite photo; Image 2 overlays a calibrated 0..1000 coordinate ruler grid (ticks every 100 units) and a cyan crosshair pin at exact target GPS (xNorm=${targetNormX}, yNorm=${targetNormY}).`
        : `Image ground footprint: ${imgWidthM.toFixed(1)}m West-East × ${imgHeightM.toFixed(1)}m North-South. xNorm in [0..1000] runs West->East; yNorm in [0..1000] runs North->South. Exact target GPS pin is at (xNorm=${targetNormX}, yNorm=${targetNormY}).`,
      osmHintText,
      `Strict precision instructions:`,
      `1. Identify ONLY the single target building roof directly underneath the cyan crosshair at (${targetNormX}, ${targetNormY}) — EVEN IF IT IS A SMALL residential house, room, or shed (3m×3m to 8m×8m). If (${targetNormX}, ${targetNormY}) falls slightly off a roof on an adjacent street, lane, or courtyard (within ~15m), automatically snap to the SINGLE NEAREST visible building roof instead of returning buildingFound=false. Follow the TRUE ROTATED orientation of its parapet walls (do NOT force an unrotated north-south rectangle if the building is angled!).`,
      `2. Exclude dark ground shadows, adjacent neighboring roofs, streets, and outer compound walls. Snap every corner tightly to the bright/distinct upper ROOF PARAPET CORNERS of that exact roof.`,
      `3. Return 4 exact outer corner points (or up to 6 corners if clearly L-shaped) in continuous perimeter order (xNorm, yNorm in 0..1000), reading coordinates directly off the 100-unit ruler grid.`,
      `4. Carefully scan INSIDE that target roof AND strictly within 1.0 m of its outer parapet walls for obstacles: rooftop water tanks (black, white, blue, or concrete Sintex tanks), staircase headroom/mumty rooms, AC outdoor condensers, solar water heaters, raised parapet/machine rooms, or directly adjacent taller buildings/walls within 1.0 m that cast heavy shadows onto this roof (0 to 6 items max).`,
      `5. Give realistic metric dimensions (water tank 1.2–2.2m dia × 1.5–2.2m H; staircase mumty 2.5–4.8m × 2.5–3.2m H; AC unit 1.0×0.7m × 0.9m H; adjacent taller building height above host roof 2.0–8.0m H) and an honest confidenceScore (0..100).`,
      `6. TWO-ROOF / DOUBLE-STRUCTURE CHECK: If the target building clearly has a secondary raised upper roof slab (such as a large staircase mumty room, upper penthouse slab, or split-level terrace ≥ 2.0m higher than the main terrace), return its 4 corner coordinates in upperRoofCorners (0..1000) and upperRoofHeightDeltaM, and set doubleStructureRecommended=true when elevated double-structure mounting (e.g. 6×8 ft or 7×9 ft super-structure) is advisable to clear water tanks, parapets, or two-level shadow steps.`,
    ].join('\n');

    const parts: Array<{ inlineData: { mimeType: string; data: string } } | { text: string }> = [
      {
        inlineData: {
          mimeType: satTile.mimeType,
          data: satTile.base64,
        },
      },
    ];
    if (satTile.annotatedBase64) {
      parts.push({
        inlineData: {
          mimeType: 'image/jpeg',
          data: satTile.annotatedBase64,
        },
      });
    }
    parts.push({ text: prompt });

    const responseSchema = {
      type: Type.OBJECT,
      properties: {
        buildingFound: { type: Type.BOOLEAN },
        confidenceScore: { type: Type.NUMBER },
        roofStructureType: {
          type: Type.STRING,
          enum: ['rcc_flat', 'gabled', 'shed_slope'],
        },
        estimatedBuildingHeightM: { type: Type.NUMBER },
        hasSecondaryUpperRoof: { type: Type.BOOLEAN },
        upperRoofHeightDeltaM: { type: Type.NUMBER },
        doubleStructureRecommended: { type: Type.BOOLEAN },
        doubleStructureReason: { type: Type.STRING },
        upperRoofCorners: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              xNorm: { type: Type.NUMBER },
              yNorm: { type: Type.NUMBER },
            },
            required: ['xNorm', 'yNorm'],
          },
        },
        buildingCorners: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              xNorm: { type: Type.NUMBER },
              yNorm: { type: Type.NUMBER },
            },
            required: ['xNorm', 'yNorm'],
          },
        },
        obstacles: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              name: { type: Type.STRING },
              category: {
                type: Type.STRING,
                enum: ['Water Tank', 'Building', 'Parapet', 'Tree', 'Pole', 'Custom'],
              },
              shape: {
                type: Type.STRING,
                enum: ['cylinder', 'box', 'wall'],
              },
              xNorm: { type: Type.NUMBER },
              yNorm: { type: Type.NUMBER },
              widthM: { type: Type.NUMBER },
              depthM: { type: Type.NUMBER },
              heightM: { type: Type.NUMBER },
              confidence: {
                type: Type.STRING,
                enum: ['high', 'medium'],
              },
            },
            required: ['name', 'category', 'shape', 'xNorm', 'yNorm', 'widthM', 'depthM', 'heightM'],
          },
        },
      },
      required: ['buildingFound', 'buildingCorners', 'obstacles'],
    };

    const attempts: Array<{
      model: string;
      thinkingLevel?: ThinkingLevel;
      delayMs: number;
      timeoutMs: number;
    }> = [
      { model: 'gemini-4-hydrogen', thinkingLevel: ThinkingLevel.LOW, delayMs: 0, timeoutMs: 6500 },
      { model: 'gemini-3.1-flash-lite', thinkingLevel: undefined, delayMs: 150, timeoutMs: 8500 },
      { model: 'gemini-4-hydrogen', thinkingLevel: ThinkingLevel.MEDIUM, delayMs: 250, timeoutMs: 9500 },
    ];

    let rawAiText: string | null = null;
    let lastErrMsg = '';

    for (const attempt of attempts) {
      if (attempt.delayMs > 0) {
        await new Promise((r) => setTimeout(r, attempt.delayMs));
      }
      try {
        const aiResp = await Promise.race([
          ai.models.generateContent({
            model: attempt.model,
            contents: { parts },
            config: {
              ...(attempt.thinkingLevel
                ? { thinkingConfig: { thinkingLevel: attempt.thinkingLevel } }
                : {}),
              responseMimeType: 'application/json',
              responseSchema,
            },
          }),
          new Promise<never>((_, reject) =>
            setTimeout(() => reject(new Error(`Vision timeout after ${attempt.timeoutMs}ms`)), attempt.timeoutMs)
          ),
        ]);
        if (aiResp.text && aiResp.text.trim().length > 2) {
          rawAiText = aiResp.text.trim();
          visionModelUsed = attempt.model;
          break;
        }
      } catch (err) {
        lastErrMsg = err instanceof Error ? err.message : String(err);
        const isTransient = /503|429|UNAVAILABLE|RESOURCE_EXHAUSTED|high demand|timeout|ECONNRESET/i.test(
          lastErrMsg
        );
        if (!isTransient && attempt.model === 'gemini-3.1-flash-lite') {
          break;
        }
      }
    }

    if (!rawAiText) {
      visionWarning = lastErrMsg
        ? `Satellite vision temporarily busy (${lastErrMsg.slice(0, 95)}). Click Auto-Detect to retry.`
        : 'Satellite vision scan temporarily unavailable. Click Auto-Detect to retry.';
    } else {
      try {
        const parsed = JSON.parse(rawAiText) as {
          buildingFound?: boolean;
          confidenceScore?: number;
          roofStructureType?: 'rcc_flat' | 'gabled' | 'shed_slope';
          estimatedBuildingHeightM?: number;
          hasSecondaryUpperRoof?: boolean;
          upperRoofHeightDeltaM?: number;
          doubleStructureRecommended?: boolean;
          doubleStructureReason?: string;
          upperRoofCorners?: Array<{ xNorm: number; yNorm: number }>;
          buildingCorners?: Array<{ xNorm: number; yNorm: number }>;
          obstacles?: Array<{
            name: string;
            category: 'Water Tank' | 'Building' | 'Parapet' | 'Tree' | 'Pole' | 'Custom';
            shape: 'cylinder' | 'box' | 'wall';
            xNorm: number;
            yNorm: number;
            widthM: number;
            depthM: number;
            heightM: number;
            confidence?: 'high' | 'medium';
          }>;
        };

        if (typeof parsed.confidenceScore === 'number' && Number.isFinite(parsed.confidenceScore)) {
          visionConfidence = Math.max(0, Math.min(100, Math.round(parsed.confidenceScore)));
        }

        if (
          parsed.buildingFound &&
          Array.isArray(parsed.buildingCorners) &&
          parsed.buildingCorners.length >= 4
        ) {
          const enuCorners = parsed.buildingCorners
            .slice(0, 6)
            .filter(
              (c) =>
                Number.isFinite(c.xNorm) &&
                Number.isFinite(c.yNorm) &&
                c.xNorm >= 0 &&
                c.xNorm <= 1000 &&
                c.yNorm >= 0 &&
                c.yNorm <= 1000
            )
            .map((c) => normToEnu(c.xNorm, c.yNorm));

          if (enuCorners.length >= 4) {
            const maxDist = Math.max(...enuCorners.map((p) => Math.hypot(p.x, p.y)));
            const area = serverPolygonArea(enuCorners);
            if (maxDist <= 48 && area >= 6) {
              visionCornersENU = enuCorners;
              visionCornersLatLon = enuCorners.map((p) => {
                const [cLat, cLon] = serverEnuToLatLon(lat, lon, p.x, p.y);
                return [Number(cLat.toFixed(6)), Number(cLon.toFixed(6))];
              });
            }
          }
        }

        if (
          parsed.roofStructureType === 'rcc_flat' ||
          parsed.roofStructureType === 'gabled' ||
          parsed.roofStructureType === 'shed_slope'
        ) {
          visionRoofType = parsed.roofStructureType;
        }

        if (
          typeof parsed.estimatedBuildingHeightM === 'number' &&
          Number.isFinite(parsed.estimatedBuildingHeightM) &&
          parsed.estimatedBuildingHeightM >= 2.5 &&
          parsed.estimatedBuildingHeightM <= 60
        ) {
          visionBuildingHeightM = Number(parsed.estimatedBuildingHeightM.toFixed(1));
        }

        if (Array.isArray(parsed.obstacles)) {
          parsed.obstacles.slice(0, 6).forEach((o, idx) => {
            if (
              !Number.isFinite(o.xNorm) ||
              !Number.isFinite(o.yNorm) ||
              o.xNorm < 0 ||
              o.xNorm > 1000 ||
              o.yNorm < 0 ||
              o.yNorm > 1000
            ) {
              return;
            }
            const enu = normToEnu(o.xNorm, o.yNorm);
            if (Math.hypot(enu.x, enu.y) > 28) return;
            visionObstacles.push({
              id: `auto-roof-obs-${idx + 1}`,
              name: String(o.name || o.category || 'Rooftop Object').slice(0, 32),
              category: o.category || 'Custom',
              shape: o.shape || (o.category === 'Water Tank' ? 'cylinder' : 'box'),
              offsetX: Number(enu.x.toFixed(2)),
              offsetY: Number(enu.y.toFixed(2)),
              widthM: Number(Math.max(0.5, Math.min(10, o.widthM || 1.6)).toFixed(1)),
              depthM: Number(Math.max(0.5, Math.min(10, o.depthM || 1.6)).toFixed(1)),
              heightM: Number(Math.max(0.5, Math.min(6, o.heightM || 1.6)).toFixed(1)),
              confidence: o.confidence === 'medium' ? 'medium' : 'high',
              source: 'vision',
            });
          });
        }

        if (
          parsed.hasSecondaryUpperRoof &&
          Array.isArray(parsed.upperRoofCorners) &&
          parsed.upperRoofCorners.length >= 4
        ) {
          const upperEnu = parsed.upperRoofCorners
            .slice(0, 6)
            .filter(
              (c) =>
                Number.isFinite(c.xNorm) &&
                Number.isFinite(c.yNorm) &&
                c.xNorm >= 0 &&
                c.xNorm <= 1000 &&
                c.yNorm >= 0 &&
                c.yNorm <= 1000
            )
            .map((c) => normToEnu(c.xNorm, c.yNorm));
          if (upperEnu.length >= 4 && serverPolygonArea(upperEnu) >= 3) {
            visionUpperRoofLatLon = upperEnu.map((p) => {
              const [cLat, cLon] = serverEnuToLatLon(lat, lon, p.x, p.y);
              return [Number(cLat.toFixed(6)), Number(cLon.toFixed(6))];
            });
            visionUpperRoofHeightDeltaM =
              typeof parsed.upperRoofHeightDeltaM === 'number' &&
              Number.isFinite(parsed.upperRoofHeightDeltaM)
                ? Number(Math.max(1.2, Math.min(5.0, parsed.upperRoofHeightDeltaM)).toFixed(1))
                : 2.7;
          }
        }

        const hasTallObstacle = visionObstacles.some((o) => o.heightM >= 1.6);
        if (parsed.doubleStructureRecommended || Boolean(visionUpperRoofLatLon) || hasTallObstacle) {
          visionDoubleStructureSuggestion = {
            recommended: Boolean(parsed.doubleStructureRecommended || visionUpperRoofLatLon),
            structureType: visionUpperRoofLatLon ? 'split_two_level' : 'elevated_double_structure',
            southLegFt: visionUpperRoofLatLon ? 7 : 6,
            northLegFt: visionUpperRoofLatLon ? 9 : 8,
            reason:
              (typeof parsed.doubleStructureReason === 'string' && parsed.doubleStructureReason.trim()) ||
              (visionUpperRoofLatLon
                ? `Two roof levels detected (+${visionUpperRoofHeightDeltaM ?? 2.7}m upper roof/mumty). Elevated super-structure or split two-level layout prevents midday shading.`
                : 'Tall rooftop obstacles detected. Elevated 6×8 ft double-structure clears parapet and tank shadows.'),
          };
        }
      } catch (err) {
        visionWarning =
          err instanceof Error
            ? `Satellite vision parse error: ${err.message.slice(0, 95)}`
            : 'Satellite vision scan response could not be parsed.';
      }
    }
  }

  // Cross-verify OSM footprint vs. High-Res Satellite Vision corners so stale/shifted OSM shapes don't misalign the roof
  const hasOsmHost = Boolean(osmResult.host);
  const hasVisionCorners = Boolean(visionCornersENU && visionCornersLatLon);

  let selectedPolygonLatLon: Array<[number, number]> | undefined;
  let selectedPolygonENU: Array<{ x: number; y: number }> | undefined;
  let source: 'osm_plus_vision' | 'vision_hd_refined' | 'osm_only' | 'vision_only' | 'fallback_rect' =
    'fallback_rect';
  let confidenceScore = 45;

  if (hasOsmHost && hasVisionCorners && osmResult.host && visionCornersENU && visionCornersLatLon) {
    const vCx = visionCornersENU.reduce((s, p) => s + p.x, 0) / visionCornersENU.length;
    const vCy = visionCornersENU.reduce((s, p) => s + p.y, 0) / visionCornersENU.length;
    const centroidOffsetM = Math.hypot(osmResult.host.cx - vCx, osmResult.host.cy - vCy);
    const visionContainsPin = serverIsPointInPolygon(0, 0, visionCornersENU);

    const visionDistEdge = serverDistPointToPolygonEdges(0, 0, visionCornersENU);
    if (centroidOffsetM <= 3.8 && (osmResult.host.contains || osmResult.host.distEdge <= 2.2)) {
      // OSM and Updated HD Satellite Imagery agree tightly! Use OSM geodetic footprint + Vision rooftop objects
      selectedPolygonLatLon = osmResult.host.coords;
      selectedPolygonENU = osmResult.host.enu;
      source = 'osm_plus_vision';
      confidenceScore = Math.max(88, Math.min(98, Math.round((95 + (visionConfidence || 88)) / 2)));
    } else if ((visionContainsPin || visionDistEdge <= 12) && visionConfidence >= 60) {
      // OSM footprint appears shifted or outdated compared to updated HD imagery — trust HD Vision corners
      selectedPolygonLatLon = visionCornersLatLon;
      selectedPolygonENU = visionCornersENU;
      source = 'vision_hd_refined';
      confidenceScore = Math.max(76, Math.min(92, visionConfidence));
    } else {
      selectedPolygonLatLon = osmResult.host.coords;
      selectedPolygonENU = osmResult.host.enu;
      source = 'osm_plus_vision';
      confidenceScore = 84;
    }
  } else if (hasOsmHost && osmResult.host) {
    selectedPolygonLatLon = osmResult.host.coords;
    selectedPolygonENU = osmResult.host.enu;
    source = visionObstacles.length > 0 ? 'osm_plus_vision' : 'osm_only';
    confidenceScore = osmResult.host.contains ? 88 : 76;
  } else if (hasVisionCorners && visionCornersLatLon && visionCornersENU) {
    selectedPolygonLatLon = visionCornersLatLon;
    selectedPolygonENU = visionCornersENU;
    source = 'vision_only';
    confidenceScore = Math.max(72, Math.min(92, visionConfidence || 82));
  }

  // Merge OSM & Vision rooftop/near obstacles, keeping ONLY objects on the roof or strictly within 1.0 m radius of the selected building perimeter
  const MAX_NEAR_RADIUS_M = 1.0;
  const mergedObstacles: Array<{
    id: string;
    name: string;
    category: 'Water Tank' | 'Building' | 'Parapet' | 'Tree' | 'Pole' | 'Custom';
    shape: 'box' | 'cylinder' | 'wall';
    offsetX: number;
    offsetY: number;
    widthM: number;
    depthM: number;
    heightM: number;
    edgeClearanceM?: number;
    confidence: 'high' | 'medium';
    source: 'osm' | 'vision';
  }> = [];

  const getObstacleEdgeClearance = (ox: number, oy: number, halfSpanM = 0) => {
    if (!selectedPolygonENU || selectedPolygonENU.length < 3) return 0;
    if (serverIsPointInPolygon(ox, oy, selectedPolygonENU)) return 0;
    const rawDist = serverDistPointToPolygonEdges(ox, oy, selectedPolygonENU);
    return Math.max(0, rawDist - halfSpanM);
  };

  for (const candidate of [...osmResult.osmObstacles, ...visionObstacles]) {
    const halfSpan = Math.min(candidate.widthM, candidate.depthM) * 0.5;
    const edgeClearance = getObstacleEdgeClearance(candidate.offsetX, candidate.offsetY, halfSpan);
    if (edgeClearance > MAX_NEAR_RADIUS_M) continue;
    const duplicate = mergedObstacles.some(
      (existing) => Math.hypot(existing.offsetX - candidate.offsetX, existing.offsetY - candidate.offsetY) < 1.2
    );
    if (!duplicate) {
      mergedObstacles.push({
        ...candidate,
        edgeClearanceM: Number(edgeClearance.toFixed(2)),
      });
    }
  }

  // Strictly identify surrounding OSM buildings within <= 1.0 m wall-to-wall clearance of the selected building
  const resolvedHostHeightM =
    osmResult.host?.heightM || visionBuildingHeightM || Number(Math.max(3, hostHeightM || 6.0).toFixed(1));
  const adjacentBuildings1m: Array<{
    osmId: number;
    name: string;
    nodesLatLon: Array<[number, number]>;
    nodesENU: Array<{ x: number; y: number }>;
    offsetX: number;
    offsetY: number;
    widthM: number;
    depthM: number;
    totalHeightFromGroundM: number;
    heightAboveHostM: number;
    edgeClearanceM: number;
    isTallerThanHost: boolean;
  }> = [];

  if (selectedPolygonENU && selectedPolygonENU.length >= 3 && Array.isArray(osmResult.buildingWays)) {
    const selectedArea = serverPolygonArea(selectedPolygonENU);
    for (const b of osmResult.buildingWays) {
      if (osmResult.host && b.osmId === osmResult.host.osmId) continue;
      if (b.areaSqM < 6) continue;
      // Skip if OSM polygon is essentially the same footprint as the vision-selected host roof
      if (serverIsPointInPolygon(b.cx, b.cy, selectedPolygonENU)) {
        const ratio = Math.min(b.areaSqM, selectedArea) / Math.max(1, Math.max(b.areaSqM, selectedArea));
        if (ratio > 0.6) continue;
      }
      const edgeDist = serverPolygonToPolygonDistance(b.enu, selectedPolygonENU);
      if (edgeDist > MAX_NEAR_RADIUS_M + 1e-4) continue;

      const xs = b.enu.map((p) => p.x);
      const ys = b.enu.map((p) => p.y);
      const widthM = Number(Math.max(2, Math.max(...xs) - Math.min(...xs)).toFixed(1));
      const depthM = Number(Math.max(2, Math.max(...ys) - Math.min(...ys)).toFixed(1));
      const isTaller = b.heightM > resolvedHostHeightM;
      const heightAboveHostM = isTaller
        ? Number(Math.max(0.5, b.heightM - resolvedHostHeightM).toFixed(1))
        : Number(Math.max(0.3, b.heightM - resolvedHostHeightM + 0.5).toFixed(1));

      adjacentBuildings1m.push({
        osmId: b.osmId,
        name: b.name,
        nodesLatLon: b.coords,
        nodesENU: b.enu.map((p) => ({ x: Number(p.x.toFixed(2)), y: Number(p.y.toFixed(2)) })),
        offsetX: Number(b.cx.toFixed(2)),
        offsetY: Number(b.cy.toFixed(2)),
        widthM,
        depthM,
        totalHeightFromGroundM: Number(b.heightM.toFixed(1)),
        heightAboveHostM,
        edgeClearanceM: Number(edgeDist.toFixed(2)),
        isTallerThanHost: isTaller,
      });
    }
    adjacentBuildings1m.sort((a, b) => {
      if (a.isTallerThanHost !== b.isTallerThanHost) return a.isTallerThanHost ? -1 : 1;
      return a.edgeClearanceM - b.edgeClearanceM;
    });
  }

  const tallerWithin1mCount = adjacentBuildings1m.filter((b) => b.isTallerThanHost).length;
  const adjacentSummary =
    adjacentBuildings1m.length > 0
      ? tallerWithin1mCount > 0
        ? ` ⚠ ${adjacentBuildings1m.length} adjacent building${adjacentBuildings1m.length === 1 ? '' : 's'} within 1.0m (${tallerWithin1mCount} taller — severe shadow risk).`
        : ` + ${adjacentBuildings1m.length} adjacent building${adjacentBuildings1m.length === 1 ? '' : 's'} within 1.0m.`
      : ' · Perimeter clear within 1.0m.';

  const imagerySourceLabel = satTile?.label || 'OpenStreetMap Geodetic';
  const message =
    source === 'osm_plus_vision'
      ? `High-accuracy lock (${confidenceScore}%): verified building footprint + ${mergedObstacles.length} near object${
          mergedObstacles.length === 1 ? '' : 's'
        } via ${imagerySourceLabel}.${adjacentSummary}`
      : source === 'vision_hd_refined'
      ? `Updated satellite alignment (${confidenceScore}%): snapped 4 corners directly to latest ${imagerySourceLabel} roof edges + ${mergedObstacles.length} near object${
          mergedObstacles.length === 1 ? '' : 's'
        }.${adjacentSummary}`
      : source === 'osm_only'
      ? `Matched OpenStreetMap building footprint (${osmResult.host?.name}, ${confidenceScore}%).${adjacentSummary}`
      : source === 'vision_only'
      ? `Detected 4 edge-aligned roof corners (${confidenceScore}%) & ${mergedObstacles.length} near object${
          mergedObstacles.length === 1 ? '' : 's'
        } from ${imagerySourceLabel}.${adjacentSummary}`
      : 'No building outline found at pin — use Pick Building to click your exact roof on HD Satellite, or drag P1–P4.';

  res.json({
    ok: true,
    source,
    buildingName: osmResult.host?.name,
    selectedPolygonLatLon,
    hostPolygonLatLon: osmResult.host?.coords,
    visionCornersLatLon,
    detectedObstacles: mergedObstacles,
    adjacentBuildings1m,
    tallerAdjacentBuildingsCount: tallerWithin1mCount,
    roofStructureType: osmResult.host?.roofStructureType || visionRoofType || 'rcc_flat',
    estimatedBuildingHeightM: resolvedHostHeightM,
    neighborBuildingsCount: adjacentBuildings1m.length,
    confidenceScore,
    imagerySourceLabel,
    imageryUpdatedLabel: imageryMeta.compactMapLabel,
    imageryCaptureDate: imageryMeta.captureMonthLabel,
    imageryResolutionM: imageryMeta.resolutionM,
    visionModelUsed,
    secondaryRoofPolygonLatLon: visionUpperRoofLatLon,
    secondaryRoofHeightDeltaM: visionUpperRoofHeightDeltaM,
    doubleStructureSuggestion: visionDoubleStructureSuggestion,
    message,
    visionWarning,
  });
}

/**
 * Multimodal Gemini AI Rooftop Structural & Height Survey Endpoint.
 * Accepts satellite crop + directional photos (North, East, South, West, Overview)
 * + extracted 360° walkaround video keyframes to detect:
 *  - Roof construction & two-level roofs (main terrace + upper roof/mumty)
 *  - Object & obstacle heights (water tanks, parapet wall, headroom, AC units)
 *  - Optimal mounting recommendation (Standard Low-Tilt vs Elevated Double-Structure vs Split Two-Level)
 */
async function handleRoofAiSiteSurvey(req: express.Request, res: express.Response) {
  const ai = getServerGeminiClient();
  if (!ai) {
    res.status(503).json({
      ok: false,
      error: 'AI rooftop vision is not configured on this server (missing GEMINI_API_KEY).',
    });
    return;
  }

  const lat = Number(req.body?.lat);
  const lon = Number(req.body?.lon);
  const roofAreaSqM = Number(req.body?.roofAreaSqM || 0);
  const roofWidthM = Number(req.body?.roofWidthM || 0);
  const roofDepthM = Number(req.body?.roofDepthM || 0);
  const hostHeightM = Number(req.body?.hostHeightM || 6.0);
  const userStructureHeightHintFt = Number(req.body?.structureHeightHintFt || 0);
  const notes = typeof req.body?.notes === 'string' ? req.body.notes.slice(0, 400) : '';

  const directionalPhotos = Array.isArray(req.body?.directionalPhotos)
    ? (req.body.directionalPhotos as Array<{ direction?: string; mimeType?: string; data?: string }>)
        .filter(
          (p) =>
            p &&
            typeof p.data === 'string' &&
            p.data.length > 100 &&
            p.data.length <= 4_500_000
        )
        .slice(0, 6)
    : [];

  const videoKeyframes = Array.isArray(req.body?.videoKeyframes)
    ? (req.body.videoKeyframes as Array<{ timestampSec?: number; mimeType?: string; data?: string }>)
        .filter(
          (f) =>
            f &&
            typeof f.data === 'string' &&
            f.data.length > 100 &&
            f.data.length <= 3_000_000
        )
        .slice(0, 8)
    : [];

  const satelliteCropBase64 =
    typeof req.body?.satelliteCropBase64 === 'string' &&
    req.body.satelliteCropBase64.length > 100 &&
    req.body.satelliteCropBase64.length <= 3_800_000
      ? req.body.satelliteCropBase64.trim()
      : '';

  if (directionalPhotos.length === 0 && videoKeyframes.length === 0 && !satelliteCropBase64) {
    res.status(400).json({
      ok: false,
      error: 'Please capture or upload at least one directional roof photo or a 360° roof video.',
    });
    return;
  }

  const parts: Array<{ inlineData: { mimeType: string; data: string } } | { text: string }> = [];

  if (satelliteCropBase64) {
    parts.push({
      text: 'IMAGE — Aerial Satellite View of Target Roof (Top = True North, Right = East, Bottom = South, Left = West):',
    });
    parts.push({
      inlineData: {
        mimeType: 'image/jpeg',
        data: satelliteCropBase64,
      },
    });
  }

  directionalPhotos.forEach((photo, idx) => {
    const dirLabel = String(photo.direction || `Photo ${idx + 1}`).toUpperCase();
    const safeMime =
      typeof photo.mimeType === 'string' && /^image\/(jpeg|jpg|png|webp)$/.test(photo.mimeType)
        ? photo.mimeType === 'image/jpg'
          ? 'image/jpeg'
          : photo.mimeType
        : 'image/jpeg';
    parts.push({ text: `DIRECTIONAL ROOF PHOTO — Facing ${dirLabel}:` });
    parts.push({ inlineData: { mimeType: safeMime, data: photo.data! } });
  });

  videoKeyframes.forEach((frame, idx) => {
    const ts = Number.isFinite(Number(frame.timestampSec))
      ? `${Number(frame.timestampSec).toFixed(1)}s`
      : `#${idx + 1}`;
    const safeMime =
      typeof frame.mimeType === 'string' && /^image\/(jpeg|jpg|png|webp)$/.test(frame.mimeType)
        ? frame.mimeType === 'image/jpg'
          ? 'image/jpeg'
          : frame.mimeType
        : 'image/jpeg';
    parts.push({ text: `360° ROOFTOP WALKAROUND VIDEO KEYFRAME ${idx + 1}/${videoKeyframes.length} (t=${ts}):` });
    parts.push({ inlineData: { mimeType: safeMime, data: frame.data! } });
  });

  const surveyPrompt = [
    `You are a senior solar structural & civil engineer surveying an Indian residential/commercial rooftop from site photos, 360° video frames, and satellite imagery.`,
    `Site context: GPS (${Number.isFinite(lat) ? lat.toFixed(5) : 'N/A'}, ${Number.isFinite(lon) ? lon.toFixed(5) : 'N/A'}), Selected Roof Footprint: ${roofAreaSqM > 0 ? `${roofAreaSqM.toFixed(1)} m² (${roofWidthM.toFixed(1)}m × ${roofDepthM.toFixed(1)}m)` : 'Not yet measured'}, Base Building Height: ${hostHeightM.toFixed(1)} m.`,
    userStructureHeightHintFt > 0
      ? `Installer preferred clearance / structure height target: ${userStructureHeightHintFt} ft.`
      : '',
    notes ? `Installer field notes: ${notes}` : '',
    `Analyze ALL provided directional photos (North/East/South/West) and 360° video frames carefully and return strict JSON:`,
    `1. Construction Identification: Classify the exact roof construction (e.g. "RCC Flat Terrace with Parapet", "RCC Flat + Elevated Upper Mumty/Headroom Slab", "Sloped Metal/Tin Shed", "Tiled Pitched Roof") and estimate parapet wall height in meters.`,
    `2. Two-Roof / Multi-Level Detection: Determine whether there are TWO distinct roof levels (e.g. a main lower terrace plus an upper staircase mumty / lift room / duplex upper slab). If yes, set hasTwoRoofs=true, roofLevelsCount=2, and estimate upperRoofZone offset (in ENU meters from roof center where +X=East, +Y=North), widthM, depthM, heightAboveMainRoofM, and whether the upper slab itself can hold solar panels.`,
    `3. Object & Obstacle Height Identification: List every real physical obstacle visible on or directly bordering the roof (overhead water tanks, staircase mumty walls, AC outdoor units, solar water heaters, tall parapets, adjacent taller walls/buildings, trees/poles) with realistic heightM, widthM, depthM, directionFromCenter (N/NE/E/SE/S/SW/W/NW/Center), and ENU meter offsets (offsetX, offsetY within +/- half of roof span).`,
    `4. Double-Structure & Mounting Recommendation: Based on detected construction, two roof levels, and obstacle heights, recommend either:`,
    `   - "standard_low_tilt" (2–3 ft legs) if roof is open and unobstructed,`,
    `   - "elevated_double_structure" (high-rise super-structure e.g. 6×8 ft, 7×9 ft, or 8×10 ft legs) when tall parapets, water tanks, or roof activity require elevating panels above obstacles and keeping usable walking space underneath, OR`,
    `   - "split_two_level" when two roof levels exist and splitting or bridging arrays across main terrace + upper roof gives the cleanest shadow-free True South yield.`,
    `5. Give realistic southLegFt, northLegFt, tiltDeg (typically 10–18° facing True South 180° in India), clearanceOverObstaclesM, a clear technical reason, and actionable South-facing panel placement guidance.`,
  ]
    .filter(Boolean)
    .join('\n');

  parts.push({ text: surveyPrompt });

  const surveySchema = {
    type: Type.OBJECT,
    properties: {
      constructionType: { type: Type.STRING },
      roofStructureType: {
        type: Type.STRING,
        enum: ['rcc_flat', 'gabled', 'shed_slope'],
      },
      parapetHeightM: { type: Type.NUMBER },
      roofLevelsCount: { type: Type.INTEGER },
      hasTwoRoofs: { type: Type.BOOLEAN },
      upperRoofZone: {
        type: Type.OBJECT,
        properties: {
          detected: { type: Type.BOOLEAN },
          label: { type: Type.STRING },
          heightAboveMainRoofM: { type: Type.NUMBER },
          offsetX: { type: Type.NUMBER },
          offsetY: { type: Type.NUMBER },
          widthM: { type: Type.NUMBER },
          depthM: { type: Type.NUMBER },
          usableForPanels: { type: Type.BOOLEAN },
        },
        required: ['detected', 'label', 'heightAboveMainRoofM', 'offsetX', 'offsetY', 'widthM', 'depthM', 'usableForPanels'],
      },
      detectedObstacles: {
        type: Type.ARRAY,
        items: {
          type: Type.OBJECT,
          properties: {
            name: { type: Type.STRING },
            category: {
              type: Type.STRING,
              enum: ['Water Tank', 'Building', 'Parapet', 'Tree', 'Pole', 'Custom'],
            },
            shape: {
              type: Type.STRING,
              enum: ['cylinder', 'box', 'wall'],
            },
            directionFromCenter: { type: Type.STRING },
            offsetX: { type: Type.NUMBER },
            offsetY: { type: Type.NUMBER },
            widthM: { type: Type.NUMBER },
            depthM: { type: Type.NUMBER },
            heightM: { type: Type.NUMBER },
          },
          required: ['name', 'category', 'shape', 'offsetX', 'offsetY', 'widthM', 'depthM', 'heightM'],
        },
      },
      doubleStructureRecommendation: {
        type: Type.OBJECT,
        properties: {
          recommended: { type: Type.BOOLEAN },
          structureType: {
            type: Type.STRING,
            enum: ['standard_low_tilt', 'elevated_double_structure', 'split_two_level'],
          },
          southLegFt: { type: Type.NUMBER },
          northLegFt: { type: Type.NUMBER },
          tiltDeg: { type: Type.NUMBER },
          clearanceOverObstaclesM: { type: Type.NUMBER },
          reason: { type: Type.STRING },
          placementGuidance: { type: Type.STRING },
        },
        required: [
          'recommended',
          'structureType',
          'southLegFt',
          'northLegFt',
          'tiltDeg',
          'clearanceOverObstaclesM',
          'reason',
          'placementGuidance',
        ],
      },
      confidenceScore: { type: Type.NUMBER },
      summary: { type: Type.STRING },
    },
    required: [
      'constructionType',
      'roofStructureType',
      'parapetHeightM',
      'roofLevelsCount',
      'hasTwoRoofs',
      'upperRoofZone',
      'detectedObstacles',
      'doubleStructureRecommendation',
      'confidenceScore',
      'summary',
    ],
  };

  const modelsToTry: Array<{ model: string; thinkingLevel?: ThinkingLevel; timeoutMs: number }> = [
    { model: 'gemini-4-hydrogen', thinkingLevel: ThinkingLevel.MEDIUM, timeoutMs: 28000 },
    { model: 'gemini-3.1-flash-lite', thinkingLevel: undefined, timeoutMs: 20000 },
  ];

  let lastError = '';
  for (const attempt of modelsToTry) {
    try {
      const response = await Promise.race([
        ai.models.generateContent({
          model: attempt.model,
          contents: { parts },
          config: {
            ...(attempt.thinkingLevel
              ? { thinkingConfig: { thinkingLevel: attempt.thinkingLevel } }
              : {}),
            responseMimeType: 'application/json',
            responseSchema: surveySchema,
          },
        }),
        new Promise<never>((_, reject) =>
          setTimeout(() => reject(new Error(`AI survey timeout after ${attempt.timeoutMs}ms`)), attempt.timeoutMs)
        ),
      ]);

      const rawText = (response.text || '').trim();
      if (!rawText) continue;

      const parsed = JSON.parse(rawText) as {
        constructionType: string;
        roofStructureType: 'rcc_flat' | 'gabled' | 'shed_slope';
        parapetHeightM: number;
        roofLevelsCount: number;
        hasTwoRoofs: boolean;
        upperRoofZone: {
          detected: boolean;
          label: string;
          heightAboveMainRoofM: number;
          offsetX: number;
          offsetY: number;
          widthM: number;
          depthM: number;
          usableForPanels: boolean;
        };
        detectedObstacles: Array<{
          name: string;
          category: 'Water Tank' | 'Building' | 'Parapet' | 'Tree' | 'Pole' | 'Custom';
          shape: 'cylinder' | 'box' | 'wall';
          directionFromCenter?: string;
          offsetX: number;
          offsetY: number;
          widthM: number;
          depthM: number;
          heightM: number;
        }>;
        doubleStructureRecommendation: {
          recommended: boolean;
          structureType: 'standard_low_tilt' | 'elevated_double_structure' | 'split_two_level';
          southLegFt: number;
          northLegFt: number;
          tiltDeg: number;
          clearanceOverObstaclesM: number;
          reason: string;
          placementGuidance: string;
        };
        confidenceScore: number;
        summary: string;
      };

      const maxSpanX = Math.max(4, (roofWidthM || 12) * 0.55);
      const maxSpanY = Math.max(4, (roofDepthM || 10) * 0.55);
      const clamp = (v: number, min: number, max: number) =>
        Number(Math.max(min, Math.min(max, Number.isFinite(v) ? v : 0)).toFixed(2));

      const sanitizedObstacles = (parsed.detectedObstacles || []).slice(0, 8).map((o, i) => ({
        id: `ai-survey-obs-${Date.now()}-${i + 1}`,
        name: String(o.name || o.category || 'Rooftop Obstacle').slice(0, 36),
        category: o.category || 'Custom',
        shape: o.shape || (o.category === 'Water Tank' ? 'cylinder' : 'box'),
        directionFromCenter: o.directionFromCenter || 'Center',
        offsetX: clamp(o.offsetX, -maxSpanX, maxSpanX),
        offsetY: clamp(o.offsetY, -maxSpanY, maxSpanY),
        widthM: clamp(o.widthM || 1.4, 0.4, 10),
        depthM: clamp(o.depthM || 1.4, 0.4, 10),
        heightM: clamp(o.heightM || 1.5, 0.4, 8),
        source: 'vision' as const,
      }));

      // Compute secondary upper roof polygon lat/lon if detected
      let upperRoofPolygonLatLon: Array<[number, number]> | undefined;
      if (parsed.hasTwoRoofs && parsed.upperRoofZone?.detected && Number.isFinite(lat) && Number.isFinite(lon)) {
        const ucx = clamp(parsed.upperRoofZone.offsetX, -maxSpanX, maxSpanX);
        const ucy = clamp(parsed.upperRoofZone.offsetY, -maxSpanY, maxSpanY);
        const uhw = clamp(parsed.upperRoofZone.widthM || 3.4, 1.5, Math.max(3, maxSpanX * 1.3)) / 2;
        const uhd = clamp(parsed.upperRoofZone.depthM || 3.0, 1.5, Math.max(3, maxSpanY * 1.3)) / 2;
        const corners = [
          { x: ucx - uhw, y: ucy - uhd },
          { x: ucx + uhw, y: ucy - uhd },
          { x: ucx + uhw, y: ucy + uhd },
          { x: ucx - uhw, y: ucy + uhd },
        ];
        upperRoofPolygonLatLon = corners.map((c) => {
          const [cLat, cLon] = serverEnuToLatLon(lat, lon, c.x, c.y);
          return [Number(cLat.toFixed(6)), Number(cLon.toFixed(6))];
        });
      }

      res.json({
        ok: true,
        modelUsed: attempt.model,
        analyzedPhotosCount: directionalPhotos.length,
        analyzedVideoFramesCount: videoKeyframes.length,
        constructionType: parsed.constructionType || 'RCC Flat Terrace',
        roofStructureType: parsed.roofStructureType || 'rcc_flat',
        parapetHeightM: clamp(parsed.parapetHeightM || 1.0, 0.2, 2.5),
        roofLevelsCount: parsed.hasTwoRoofs ? 2 : 1,
        hasTwoRoofs: Boolean(parsed.hasTwoRoofs),
        upperRoofZone: {
          ...parsed.upperRoofZone,
          heightAboveMainRoofM: clamp(parsed.upperRoofZone?.heightAboveMainRoofM || 2.7, 1.0, 6.0),
          polygonLatLon: upperRoofPolygonLatLon,
        },
        detectedObstacles: sanitizedObstacles,
        doubleStructureRecommendation: {
          ...parsed.doubleStructureRecommendation,
          southLegFt: clamp(parsed.doubleStructureRecommendation?.southLegFt || 6, 1.5, 14),
          northLegFt: clamp(parsed.doubleStructureRecommendation?.northLegFt || 8, 2.0, 16),
          tiltDeg: clamp(parsed.doubleStructureRecommendation?.tiltDeg || 14, 5, 30),
          clearanceOverObstaclesM: clamp(
            parsed.doubleStructureRecommendation?.clearanceOverObstaclesM || 2.1,
            0.5,
            5.0
          ),
        },
        confidenceScore: Math.max(40, Math.min(99, Math.round(parsed.confidenceScore || 84))),
        summary: parsed.summary || 'Completed multimodal rooftop structural and height survey.',
      });
      return;
    } catch (err) {
      lastError = err instanceof Error ? err.message : String(err);
    }
  }

  res.status(502).json({
    ok: false,
    error: lastError
      ? `AI rooftop media analysis failed: ${lastError.slice(0, 140)}`
      : 'AI rooftop media analysis could not complete. Please retry.',
  });
}

type ServerInverterBrandId =
  | 'solarman'
  | 'growatt'
  | 'soliscloud'
  | 'sungrow'
  | 'goodwe'
  | 'polycab'
  | 'fronius'
  | 'enphase'
  | 'custom_bridge';

interface ServerInverterProviderInfo {
  id: ServerInverterBrandId;
  name: string;
  portalName: string;
  subBrands: string;
  cloudApiConfigured: boolean;
  cloudApiMode: 'native_api' | 'custom_bridge';
  requiredFields: Array<'stationId' | 'loggerSerial'>;
  envVars: string[];
  csvExportHint: string;
}

function getServerInverterCatalog(): ServerInverterProviderInfo[] {
  const hasSolarman = Boolean(
    process.env.INVERTER_SOLARMAN_APP_ID &&
      process.env.INVERTER_SOLARMAN_APP_SECRET &&
      process.env.INVERTER_SOLARMAN_USERNAME &&
      process.env.INVERTER_SOLARMAN_PASSWORD
  );
  const hasSolis = Boolean(
    process.env.INVERTER_SOLIS_KEY_ID && process.env.INVERTER_SOLIS_KEY_SECRET
  );
  const hasGrowatt = Boolean(process.env.INVERTER_GROWATT_API_TOKEN);
  const hasSungrow = Boolean(
    process.env.INVERTER_SUNGROW_APP_KEY &&
      process.env.INVERTER_SUNGROW_ACCESS_KEY &&
      process.env.INVERTER_SUNGROW_TOKEN
  );
  const hasGoodwe = Boolean(
    process.env.INVERTER_GOODWE_ACCOUNT && process.env.INVERTER_GOODWE_PASSWORD
  );
  const hasFronius = Boolean(
    process.env.INVERTER_FRONIUS_ACCESS_KEY_ID && process.env.INVERTER_FRONIUS_ACCESS_KEY_VALUE
  );
  const hasEnphase = Boolean(
    process.env.INVERTER_ENPHASE_API_KEY && process.env.INVERTER_ENPHASE_ACCESS_TOKEN
  );
  const hasCustomBridge = Boolean(process.env.INVERTER_CUSTOM_BRIDGE_URL);

  return [
    {
      id: 'solarman',
      name: 'Solarman',
      portalName: 'Solarman Smart / Business',
      subBrands: 'Deye, V-Sole, KSolare, Sofar, Havells, Polycab, Luminous, Microtek',
      cloudApiConfigured: hasSolarman,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId', 'loggerSerial'],
      envVars: [
        'INVERTER_SOLARMAN_APP_ID',
        'INVERTER_SOLARMAN_APP_SECRET',
        'INVERTER_SOLARMAN_USERNAME',
        'INVERTER_SOLARMAN_PASSWORD',
      ],
      csvExportHint: 'Solarman Web → Plant → Statistics → Daily → Export CSV',
    },
    {
      id: 'growatt',
      name: 'Growatt',
      portalName: 'ShinePhone / ShineServer',
      subBrands: 'Growatt MIN, MIC, MOD, SPH, SPF Series',
      cloudApiConfigured: hasGrowatt,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId', 'loggerSerial'],
      envVars: ['INVERTER_GROWATT_API_TOKEN'],
      csvExportHint: 'ShineServer → Plant Energy → Daily Table → Export Excel/CSV',
    },
    {
      id: 'soliscloud',
      name: 'SolisCloud',
      portalName: 'SolisCloud Monitoring',
      subBrands: 'Ginlong Solis On-Grid & Hybrid Inverters',
      cloudApiConfigured: hasSolis,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId', 'loggerSerial'],
      envVars: ['INVERTER_SOLIS_KEY_ID', 'INVERTER_SOLIS_KEY_SECRET'],
      csvExportHint: 'SolisCloud → Plant → Report → Daily Generation CSV',
    },
    {
      id: 'sungrow',
      name: 'Sungrow',
      portalName: 'iSolarCloud',
      subBrands: 'Sungrow SG / SH Residential & C&I Series',
      cloudApiConfigured: hasSungrow,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId', 'loggerSerial'],
      envVars: [
        'INVERTER_SUNGROW_APP_KEY',
        'INVERTER_SUNGROW_ACCESS_KEY',
        'INVERTER_SUNGROW_TOKEN',
      ],
      csvExportHint: 'iSolarCloud → Report → Plant Daily Statistics → Export CSV',
    },
    {
      id: 'goodwe',
      name: 'GoodWe',
      portalName: 'SEMS Portal',
      subBrands: 'GoodWe DNS, XS, SDT, ET, EH Series',
      cloudApiConfigured: hasGoodwe,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId', 'loggerSerial'],
      envVars: ['INVERTER_GOODWE_ACCOUNT', 'INVERTER_GOODWE_PASSWORD'],
      csvExportHint: 'SEMS Portal → Reports → Power Station Daily Generation CSV',
    },
    {
      id: 'polycab',
      name: 'Polycab Solar',
      portalName: 'Polycab Solar Monitoring (pv.polycabmonitoring.com)',
      subBrands: 'Polycab On-Grid & Hybrid String Inverters (PSIS / PSHS)',
      cloudApiConfigured: true,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId', 'loggerSerial'],
      envVars: [],
      csvExportHint: 'Polycab Monitoring → Plant → Reports → Daily Excel/CSV',
    },
    {
      id: 'fronius',
      name: 'Fronius',
      portalName: 'Fronius Solar.web',
      subBrands: 'Fronius Primo, Symo, GEN24 Plus',
      cloudApiConfigured: hasFronius,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId'],
      envVars: ['INVERTER_FRONIUS_ACCESS_KEY_ID', 'INVERTER_FRONIUS_ACCESS_KEY_VALUE'],
      csvExportHint: 'Solar.web → Analysis → History → Export CSV',
    },
    {
      id: 'enphase',
      name: 'Enphase',
      portalName: 'Enphase Enlighten',
      subBrands: 'IQ7 / IQ8 Microinverters & IQ Combiner',
      cloudApiConfigured: hasEnphase,
      cloudApiMode: 'native_api',
      requiredFields: ['stationId'],
      envVars: ['INVERTER_ENPHASE_API_KEY', 'INVERTER_ENPHASE_ACCESS_TOKEN'],
      csvExportHint: 'Enphase App / Enlighten → Reports → Daily Energy Production CSV',
    },
    {
      id: 'custom_bridge',
      name: 'Custom JSON / HA Bridge',
      portalName: 'Home Assistant / Local REST Bridge',
      subBrands: 'Any inverter via Home Assistant, Node-RED, Solar Assistant, or custom JSON endpoint',
      cloudApiConfigured: hasCustomBridge,
      cloudApiMode: 'custom_bridge',
      requiredFields: ['stationId'],
      envVars: ['INVERTER_CUSTOM_BRIDGE_URL', 'INVERTER_CUSTOM_BRIDGE_TOKEN'],
      csvExportHint: 'CSV with Date, Generation (kWh), optional Consumption / Export / Import (kWh)',
    },
  ];
}

function toIstStamp(now: Date = new Date()): { dateKey: string; iso: string; ist: string } {
  const iso = now.toISOString();
  const istParts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(now);
  const istHuman =
    new Intl.DateTimeFormat('en-IN', {
      timeZone: 'Asia/Kolkata',
      day: '2-digit',
      month: 'short',
      year: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
      hour12: true,
    }).format(now) + ' IST';
  return { dateKey: istParts, iso, ist: istHuman };
}

function readNumField(obj: Record<string, unknown>, keys: string[]): number | undefined {
  for (const key of keys) {
    const val = obj[key];
    if (typeof val === 'number' && Number.isFinite(val) && val >= 0) return val;
    if (typeof val === 'string' && val.trim() !== '') {
      const parsed = Number(val);
      if (Number.isFinite(parsed) && parsed >= 0) return parsed;
    }
  }
  return undefined;
}

async function handleInverterSync(req: express.Request, res: express.Response) {
  const body = req.body || {};
  const brand = String(body.brand || 'solarman') as ServerInverterBrandId;
  const stationId = String(body.stationId || '').trim().slice(0, 80);
  const loggerSerial = String(body.loggerSerial || '').trim().slice(0, 80);

  const catalog = getServerInverterCatalog();
  const provider = catalog.find((p) => p.id === brand);
  if (!provider) {
    res.status(400).json({ ok: false, brand, error: 'Unsupported inverter brand selected.' });
    return;
  }

  if (!provider.cloudApiConfigured) {
    res.json({
      ok: false,
      brand,
      providerName: provider.name,
      needsServerCredentials: true,
      requiredEnvVars: provider.envVars,
      message: `${provider.name} Cloud API is not configured on the server. Use Local Wi-Fi Logger IP, Home Assistant / HTTPS Bridge, or Quick Meter Entry to sync immediately.`,
    });
    return;
  }

  const stamp = toIstStamp(new Date());

  try {
    // 1. Solarman Open API (Deye, V-Sole, KSolare, Sofar, Havells, Polycab)
    if (brand === 'solarman') {
      const apiBase = (process.env.INVERTER_SOLARMAN_API_BASE || 'https://globalapi.solarmanpv.com').replace(
        /\/+$/,
        ''
      );
      const appId = process.env.INVERTER_SOLARMAN_APP_ID || '';
      const appSecret = process.env.INVERTER_SOLARMAN_APP_SECRET || '';
      const username = process.env.INVERTER_SOLARMAN_USERNAME || '';
      const passwordHash = crypto
        .createHash('sha256')
        .update(process.env.INVERTER_SOLARMAN_PASSWORD || '')
        .digest('hex');

      const tokenResp = await fetch(
        `${apiBase}/account/v1.0/token?appId=${encodeURIComponent(appId)}&language=en`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          signal: AbortSignal.timeout(9000),
          body: JSON.stringify({
            appSecret,
            email: username.includes('@') ? username : undefined,
            username: username.includes('@') ? undefined : username,
            password: passwordHash,
          }),
        }
      );
      const tokenJson = (await tokenResp.json()) as { access_token?: string; msg?: string };
      if (!tokenResp.ok || !tokenJson.access_token) {
        res.status(502).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: `Solarman authentication failed: ${tokenJson.msg || `HTTP ${tokenResp.status}`}`,
        });
        return;
      }

      if (!stationId) {
        res.status(400).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: 'Enter your Solarman Plant / Station ID to query live station telemetry.',
        });
        return;
      }

      const rtResp = await fetch(`${apiBase}/station/v1.0/realTime?language=en`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `bearer ${tokenJson.access_token}`,
        },
        signal: AbortSignal.timeout(9000),
        body: JSON.stringify({ stationId: Number(stationId) || stationId }),
      });
      const rtJson = (await rtResp.json()) as Record<string, unknown>;
      if (!rtResp.ok || rtJson.success === false) {
        res.status(502).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: `Solarman station sync error: ${String(rtJson.msg || `HTTP ${rtResp.status}`)}`,
        });
        return;
      }

      const livePowerW = readNumField(rtJson, ['generationPower']) ?? 0;
      const todayGenKwh = readNumField(rtJson, ['generationValue']) ?? 0;
      const todayUsageKwh = readNumField(rtJson, ['useValue']);
      const todayExportKwh = readNumField(rtJson, ['wireValue', 'gridValue']);
      const todayImportKwh = readNumField(rtJson, ['buyValue']);
      const lifetimeKwh = readNumField(rtJson, ['generationTotal']);
      const hasSmartMeter =
        todayUsageKwh !== undefined || todayExportKwh !== undefined || todayImportKwh !== undefined;

      res.json({
        ok: true,
        brand,
        providerName: provider.name,
        message: `Synced live Solarman station #${stationId}`,
        telemetry: {
          dateKey: stamp.dateKey,
          todayGenKwh: Number(todayGenKwh.toFixed(2)),
          livePowerKw: Number((livePowerW / 1000).toFixed(2)),
          ...(todayUsageKwh !== undefined ? { todayUsageKwh: Number(todayUsageKwh.toFixed(2)) } : {}),
          ...(todayExportKwh !== undefined ? { todayExportKwh: Number(todayExportKwh.toFixed(2)) } : {}),
          ...(todayImportKwh !== undefined ? { todayImportKwh: Number(todayImportKwh.toFixed(2)) } : {}),
          ...(lifetimeKwh !== undefined ? { lifetimeKwh: Number(lifetimeKwh.toFixed(1)) } : {}),
          hasSmartMeter,
          syncedAtIso: stamp.iso,
          syncedAtIst: stamp.ist,
          statusNote: `Solarman live API · Station ${stationId}`,
        },
      });
      return;
    }

    // 2. SolisCloud API (HMAC-SHA1 signed request)
    if (brand === 'soliscloud') {
      const apiBase = (process.env.INVERTER_SOLIS_API_BASE || 'https://www.soliscloud.com:13333').replace(
        /\/+$/,
        ''
      );
      const keyId = process.env.INVERTER_SOLIS_KEY_ID || '';
      const keySecret = process.env.INVERTER_SOLIS_KEY_SECRET || '';
      if (!stationId && !loggerSerial) {
        res.status(400).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: 'Enter your SolisCloud Station ID or Inverter Serial Number.',
        });
        return;
      }

      const apiPath = loggerSerial ? '/v1/api/inverterDetail' : '/v1/api/stationDetail';
      const reqBodyStr = JSON.stringify(loggerSerial ? { sn: loggerSerial } : { id: stationId });
      const contentMd5 = crypto.createHash('md5').update(reqBodyStr).digest('base64');
      const gmtDate = new Date().toUTCString();
      const canonical = `POST\n${contentMd5}\napplication/json\n${gmtDate}\n${apiPath}`;
      const signature = crypto
        .createHmac('sha1', keySecret)
        .update(canonical)
        .digest('base64');

      const solisResp = await fetch(`${apiBase}${apiPath}`, {
        method: 'POST',
        signal: AbortSignal.timeout(9000),
        headers: {
          'Content-Type': 'application/json;charset=UTF-8',
          'Content-MD5': contentMd5,
          Date: gmtDate,
          Authorization: `API ${keyId}:${signature}`,
        },
        body: reqBodyStr,
      });
      const solisJson = (await solisResp.json()) as {
        success?: boolean;
        msg?: string;
        data?: Record<string, unknown>;
      };
      if (!solisResp.ok || !solisJson.success || !solisJson.data) {
        res.status(502).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: `SolisCloud sync failed: ${solisJson.msg || `HTTP ${solisResp.status}`}`,
        });
        return;
      }

      const d = solisJson.data;
      const todayGenKwh = readNumField(d, ['eToday', 'dayEnergy']) ?? 0;
      const livePowerKw = readNumField(d, ['pac', 'power']) ?? 0;
      const todayUsageKwh = readNumField(d, ['homeLoadTodayEnergy', 'familyLoadPowerToday']);
      const todayExportKwh = readNumField(d, ['gridSellTodayEnergy']);
      const todayImportKwh = readNumField(d, ['gridPurchasedTodayEnergy']);
      const lifetimeKwh = readNumField(d, ['eTotal', 'allEnergy']);
      const hasSmartMeter =
        todayUsageKwh !== undefined || todayExportKwh !== undefined || todayImportKwh !== undefined;

      res.json({
        ok: true,
        brand,
        providerName: provider.name,
        message: `Synced live SolisCloud telemetry (${loggerSerial || stationId})`,
        telemetry: {
          dateKey: stamp.dateKey,
          todayGenKwh: Number(todayGenKwh.toFixed(2)),
          livePowerKw: Number(livePowerKw.toFixed(2)),
          ...(todayUsageKwh !== undefined ? { todayUsageKwh: Number(todayUsageKwh.toFixed(2)) } : {}),
          ...(todayExportKwh !== undefined ? { todayExportKwh: Number(todayExportKwh.toFixed(2)) } : {}),
          ...(todayImportKwh !== undefined ? { todayImportKwh: Number(todayImportKwh.toFixed(2)) } : {}),
          ...(lifetimeKwh !== undefined ? { lifetimeKwh: Number(lifetimeKwh.toFixed(1)) } : {}),
          hasSmartMeter,
          syncedAtIso: stamp.iso,
          syncedAtIst: stamp.ist,
          statusNote: `SolisCloud live API · ${loggerSerial || stationId}`,
        },
      });
      return;
    }

    // 3. Growatt ShineServer OpenAPI
    if (brand === 'growatt') {
      const apiBase = (process.env.INVERTER_GROWATT_API_BASE || 'https://openapi.growatt.com').replace(
        /\/+$/,
        ''
      );
      const token = process.env.INVERTER_GROWATT_API_TOKEN || '';
      if (!stationId) {
        res.status(400).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: 'Enter your Growatt Plant ID to fetch live generation.',
        });
        return;
      }
      const gResp = await fetch(
        `${apiBase}/v1/plant/data?plant_id=${encodeURIComponent(stationId)}`,
        {
          method: 'GET',
          signal: AbortSignal.timeout(9000),
          headers: { token },
        }
      );
      const gJson = (await gResp.json()) as {
        error_code?: number;
        error_msg?: string;
        data?: Record<string, unknown>;
      };
      if (!gResp.ok || (gJson.error_code && gJson.error_code !== 0) || !gJson.data) {
        res.status(502).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: `Growatt OpenAPI sync failed: ${gJson.error_msg || `HTTP ${gResp.status}`}`,
        });
        return;
      }
      const d = gJson.data;
      const todayGenKwh = readNumField(d, ['today_energy', 'eToday']) ?? 0;
      const rawPowerW = readNumField(d, ['current_power', 'pac']) ?? 0;
      const livePowerKw = rawPowerW > 50 ? rawPowerW / 1000 : rawPowerW;
      const lifetimeKwh = readNumField(d, ['total_energy', 'eTotal']);
      const todayUsageKwh = readNumField(d, ['today_load_energy', 'use_energy_today']);
      const todayExportKwh = readNumField(d, ['today_export_energy', 'grid_sell_today']);
      const todayImportKwh = readNumField(d, ['today_import_energy', 'grid_buy_today']);
      const hasSmartMeter =
        todayUsageKwh !== undefined || todayExportKwh !== undefined || todayImportKwh !== undefined;

      res.json({
        ok: true,
        brand,
        providerName: provider.name,
        message: `Synced live Growatt plant #${stationId}`,
        telemetry: {
          dateKey: stamp.dateKey,
          todayGenKwh: Number(todayGenKwh.toFixed(2)),
          livePowerKw: Number(livePowerKw.toFixed(2)),
          ...(todayUsageKwh !== undefined ? { todayUsageKwh: Number(todayUsageKwh.toFixed(2)) } : {}),
          ...(todayExportKwh !== undefined ? { todayExportKwh: Number(todayExportKwh.toFixed(2)) } : {}),
          ...(todayImportKwh !== undefined ? { todayImportKwh: Number(todayImportKwh.toFixed(2)) } : {}),
          ...(lifetimeKwh !== undefined ? { lifetimeKwh: Number(lifetimeKwh.toFixed(1)) } : {}),
          hasSmartMeter,
          syncedAtIso: stamp.iso,
          syncedAtIst: stamp.ist,
          statusNote: `Growatt ShineServer API · Plant ${stationId}`,
        },
      });
      return;
    }

    // 4. Custom JSON / Home Assistant / Local Bridge
    if (brand === 'custom_bridge') {
      const bridgeUrl = process.env.INVERTER_CUSTOM_BRIDGE_URL || '';
      const bridgeToken = process.env.INVERTER_CUSTOM_BRIDGE_TOKEN || '';
      let parsedUrl: URL;
      try {
        parsedUrl = new URL(bridgeUrl);
        if (parsedUrl.protocol !== 'https:' && parsedUrl.protocol !== 'http:') {
          throw new Error('Bridge URL must be http or https.');
        }
      } catch {
        res.status(400).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: 'INVERTER_CUSTOM_BRIDGE_URL is not a valid HTTP/HTTPS URL.',
        });
        return;
      }

      const headers: Record<string, string> = { Accept: 'application/json' };
      if (bridgeToken) headers.Authorization = `Bearer ${bridgeToken}`;

      const bResp = await fetch(parsedUrl.toString(), {
        method: 'GET',
        signal: AbortSignal.timeout(9000),
        headers,
      });
      if (!bResp.ok) {
        res.status(502).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: `Custom bridge returned HTTP ${bResp.status}.`,
        });
        return;
      }

      const raw = (await bResp.json()) as Record<string, unknown>;
      const dataObj =
        raw && typeof raw.data === 'object' && raw.data !== null
          ? (raw.data as Record<string, unknown>)
          : raw;

      const todayGenKwh =
        readNumField(dataObj, [
          'todayGenKwh',
          'generation_kwh',
          'pv_today_kwh',
          'eToday',
          'daily_generation',
        ]) ?? 0;
      const livePowerKw =
        readNumField(dataObj, ['livePowerKw', 'power_kw', 'pv_power_kw', 'pac_kw']) ??
        ((readNumField(dataObj, ['livePowerW', 'power_w', 'pac']) ?? 0) / 1000);
      const todayUsageKwh = readNumField(dataObj, [
        'todayUsageKwh',
        'consumption_kwh',
        'load_today_kwh',
        'home_load_kwh',
      ]);
      const todayExportKwh = readNumField(dataObj, [
        'todayExportKwh',
        'export_kwh',
        'grid_export_kwh',
        'feed_in_kwh',
      ]);
      const todayImportKwh = readNumField(dataObj, [
        'todayImportKwh',
        'import_kwh',
        'grid_import_kwh',
      ]);
      const lifetimeKwh = readNumField(dataObj, ['lifetimeKwh', 'total_kwh', 'eTotal']);
      const hasSmartMeter =
        todayUsageKwh !== undefined || todayExportKwh !== undefined || todayImportKwh !== undefined;

      res.json({
        ok: true,
        brand,
        providerName: provider.name,
        message: 'Synced live telemetry from Custom JSON Bridge',
        telemetry: {
          dateKey: stamp.dateKey,
          todayGenKwh: Number(todayGenKwh.toFixed(2)),
          livePowerKw: Number(livePowerKw.toFixed(2)),
          ...(todayUsageKwh !== undefined ? { todayUsageKwh: Number(todayUsageKwh.toFixed(2)) } : {}),
          ...(todayExportKwh !== undefined ? { todayExportKwh: Number(todayExportKwh.toFixed(2)) } : {}),
          ...(todayImportKwh !== undefined ? { todayImportKwh: Number(todayImportKwh.toFixed(2)) } : {}),
          ...(lifetimeKwh !== undefined ? { lifetimeKwh: Number(lifetimeKwh.toFixed(1)) } : {}),
          hasSmartMeter,
          syncedAtIso: stamp.iso,
          syncedAtIst: stamp.ist,
          statusNote: `Custom JSON Bridge · ${parsedUrl.hostname}`,
        },
      });
      return;
    }

    // 5. Enphase Enlighten v4
    if (brand === 'enphase') {
      const apiKey = process.env.INVERTER_ENPHASE_API_KEY || '';
      const accessToken = process.env.INVERTER_ENPHASE_ACCESS_TOKEN || '';
      if (!stationId) {
        res.status(400).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: 'Enter your Enphase System ID to fetch live telemetry.',
        });
        return;
      }
      const eResp = await fetch(
        `https://api.enphaseenergy.com/api/v4/systems/${encodeURIComponent(stationId)}/summary?key=${encodeURIComponent(apiKey)}`,
        {
          method: 'GET',
          signal: AbortSignal.timeout(9000),
          headers: { Authorization: `Bearer ${accessToken}` },
        }
      );
      const eJson = (await eResp.json()) as Record<string, unknown>;
      if (!eResp.ok) {
        res.status(502).json({
          ok: false,
          brand,
          providerName: provider.name,
          error: `Enphase API error: HTTP ${eResp.status}`,
        });
        return;
      }
      const energyTodayWh = readNumField(eJson, ['energy_today']) ?? 0;
      const currentPowerW = readNumField(eJson, ['current_power']) ?? 0;
      const energyLifetimeWh = readNumField(eJson, ['energy_lifetime']);
      res.json({
        ok: true,
        brand,
        providerName: provider.name,
        message: `Synced live Enphase System #${stationId}`,
        telemetry: {
          dateKey: stamp.dateKey,
          todayGenKwh: Number((energyTodayWh / 1000).toFixed(2)),
          livePowerKw: Number((currentPowerW / 1000).toFixed(2)),
          ...(energyLifetimeWh !== undefined
            ? { lifetimeKwh: Number((energyLifetimeWh / 1000).toFixed(1)) }
            : {}),
          hasSmartMeter: false,
          syncedAtIso: stamp.iso,
          syncedAtIst: stamp.ist,
          statusNote: `Enphase Enlighten v4 · System ${stationId}`,
        },
      });
      return;
    }

    // Remaining configured ecosystems (Sungrow / GoodWe / Fronius): honest endpoint guidance
    res.json({
      ok: false,
      brand,
      providerName: provider.name,
      message: `${provider.name} region-specific OAuth handshake requires a regional bridge URL. Configure INVERTER_CUSTOM_BRIDGE_URL or import your ${provider.name} daily CSV export directly.`,
    });
  } catch (err) {
    res.status(502).json({
      ok: false,
      brand,
      providerName: provider.name,
      error:
        err instanceof Error
          ? `Inverter cloud request failed: ${err.message}`
          : 'Inverter cloud request timed out.',
    });
  }
}

/**
 * Strict SSRF IP check: returns true if an IPv4 or IPv6 address is loopback, private,
 * link-local, cloud metadata, CGNAT, multicast, or unspecified.
 */
function isPrivateOrReservedIp(ipRaw: string): boolean {
  const ip = ipRaw.trim().toLowerCase();
  if (!ip) return true;

  // Handle IPv4-mapped IPv6 addresses like ::ffff:192.168.1.1 or ::ffff:169.254.169.254
  const mappedV4 = ip.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/);
  if (mappedV4) {
    return isPrivateOrReservedIp(mappedV4[1]);
  }

  const family = net.isIP(ip);
  if (family === 4) {
    const parts = ip.split('.').map((p) => Number(p));
    if (parts.length !== 4 || parts.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) {
      return true;
    }
    const [a, b] = parts;
    if (a === 0) return true; // 0.0.0.0/8
    if (a === 10) return true; // 10.0.0.0/8 private
    if (a === 127) return true; // 127.0.0.0/8 loopback
    if (a === 169 && b === 254) return true; // 169.254.0.0/16 link-local / cloud metadata
    if (a === 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12 private
    if (a === 192 && b === 168) return true; // 192.168.0.0/16 private
    if (a === 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 CGNAT
    if (a === 192 && b === 0) return true; // IETF protocol / TEST-NET-1
    if (a >= 224) return true; // multicast & reserved
    return false;
  }

  if (family === 6) {
    if (ip === '::' || ip === '::1') return true;
    if (ip.startsWith('fc') || ip.startsWith('fd')) return true; // Unique local fc00::/7
    if (ip.startsWith('fe8') || ip.startsWith('fe9') || ip.startsWith('fea') || ip.startsWith('feb')) {
      return true; // Link-local fe80::/10
    }
    if (ip.startsWith('ff')) return true; // Multicast
    if (ip.startsWith('::ffff:')) return true; // Any other IPv4-mapped IPv6
    return false;
  }

  return true;
}

async function validatePublicHttpsBridgeUrl(
  rawUrl: string
): Promise<{ ok: true; url: URL } | { ok: false; error: string }> {
  const trimmed = rawUrl.trim();
  if (!trimmed || trimmed.length > 240) {
    return { ok: false, error: 'Enter a valid HTTPS Bridge or Home Assistant URL.' };
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return {
      ok: false,
      error: 'Enter a complete HTTPS URL (for example https://solar.yourdomain.com/status.html).',
    };
  }

  if (parsed.protocol !== 'https:') {
    return {
      ok: false,
      error:
        'HTTPS Bridge mode requires an https:// URL. For a private http://192.168.x.x Wi-Fi stick IP, switch to Local Wi-Fi Logger IP mode.',
    };
  }

  if (parsed.username || parsed.password) {
    return {
      ok: false,
      error: 'Do not put username or password inside the URL. Use the optional Login fields instead.',
    };
  }

  const host = parsed.hostname.toLowerCase();
  if (
    !host ||
    host === 'localhost' ||
    host.endsWith('.localhost') ||
    host.endsWith('.local') ||
    host.endsWith('.internal') ||
    host === 'metadata.google.internal'
  ) {
    return {
      ok: false,
      error:
        'Local network hostnames cannot be reached by the cloud proxy. Use Local Wi-Fi Logger IP mode on your home Wi-Fi, or expose your bridge via a public HTTPS URL (such as Cloudflare Tunnel or Nabu Casa).',
    };
  }

  if (net.isIP(host)) {
    if (isPrivateOrReservedIp(host)) {
      return {
        ok: false,
        error:
          'Private LAN IPs (like 192.168.x.x or 10.x.x.x) cannot be reached by the cloud proxy. Switch to Local Wi-Fi Logger IP mode while on your home Wi-Fi.',
      };
    }
    return { ok: true, url: parsed };
  }

  try {
    const records = await dns.promises.lookup(host, { all: true });
    if (!records || records.length === 0) {
      return { ok: false, error: `Could not resolve hostname "${host}". Check your bridge URL.` };
    }
    for (const rec of records) {
      if (isPrivateOrReservedIp(rec.address)) {
        return {
          ok: false,
          error:
            'This hostname resolves to a private or reserved network address and cannot be accessed through the cloud bridge proxy.',
        };
      }
    }
  } catch {
    return {
      ok: false,
      error: `Could not resolve "${host}". Verify the HTTPS bridge address is online.`,
    };
  }

  return { ok: true, url: parsed };
}

async function handleInverterBridgeSync(req: express.Request, res: express.Response) {
  const body = req.body || {};
  const brand = String(body.brand || 'soliscloud') as ServerInverterBrandId;
  const bridgeUrlRaw = String(body.bridgeUrl || '').trim();
  const plantName = String(body.plantName || '').trim().slice(0, 80);
  const loggerSerial = String(body.loggerSerial || '').trim().slice(0, 80);
  const inverterSerial = String(body.inverterSerial || '').trim().slice(0, 80);
  const username = typeof body.username === 'string' ? body.username.trim().slice(0, 120) : '';
  const password = typeof body.password === 'string' ? body.password.slice(0, 200) : '';

  const check = await validatePublicHttpsBridgeUrl(bridgeUrlRaw);
  if (!check.ok) {
    res.status(400).json({ ok: false, brand, error: check.error });
    return;
  }

  const headers: Record<string, string> = {
    Accept: 'application/json, text/html, text/plain;q=0.9, */*;q=0.5',
    'User-Agent': 'SolarPlannerBridgeSync/1.0',
  };

  if (username) {
    const encoded = Buffer.from(`${username}:${password}`, 'utf8').toString('base64');
    headers.Authorization = `Basic ${encoded}`;
  }

  try {
    const resp = await fetch(check.url.toString(), {
      method: 'GET',
      headers,
      redirect: 'error',
      signal: AbortSignal.timeout(8000),
    });

    if (resp.status === 401 || resp.status === 403) {
      res.status(401).json({
        ok: false,
        brand,
        error:
          'Bridge endpoint rejected login (HTTP 401/403). Enter the device/bridge username & password in the Login fields and retry.',
      });
      return;
    }

    if (!resp.ok) {
      res.status(502).json({
        ok: false,
        brand,
        error: `Bridge endpoint returned HTTP ${resp.status}. Verify the URL returns Solis status.html, Home Assistant /api/states, or solar JSON.`,
      });
      return;
    }

    const contentLength = Number(resp.headers.get('content-length') || '0');
    if (Number.isFinite(contentLength) && contentLength > 524_288) {
      res.status(413).json({
        ok: false,
        brand,
        error: 'Bridge response exceeded the 512 KB safety limit.',
      });
      return;
    }

    const rawText = (await resp.text()).slice(0, 524_288);
    const parsed = parseLoggerPayload(rawText, { loggerSerial, inverterSerial, plantName });
    if (!parsed) {
      res.status(422).json({
        ok: false,
        brand,
        error:
          'Connected to your bridge URL, but no solar generation fields (todayGenKwh / webdata_today_e / Home Assistant solar sensors) were found in the response.',
      });
      return;
    }

    const stamp = toIstStamp(new Date());
    res.json({
      ok: true,
      brand,
      providerName: check.url.hostname,
      detectedFormat: parsed.detectedFormat,
      detectedLoggerSerial: parsed.loggerSerial,
      detectedInverterSerial: parsed.inverterSerial,
      detectedPlantName: parsed.plantName,
      detectedModelName: parsed.modelName,
      detectedCapacityKwp: parsed.installedCapacityKwp,
      detectedExportTariffInr: parsed.exportTariffInr,
      message: parsed.summaryNote,
      telemetry: {
        dateKey: stamp.dateKey,
        todayGenKwh: parsed.todayGenKwh ?? 0,
        livePowerKw: parsed.livePowerKw ?? 0,
        ...(parsed.todayUsageKwh !== undefined ? { todayUsageKwh: parsed.todayUsageKwh } : {}),
        ...(parsed.todayExportKwh !== undefined ? { todayExportKwh: parsed.todayExportKwh } : {}),
        ...(parsed.todayImportKwh !== undefined ? { todayImportKwh: parsed.todayImportKwh } : {}),
        ...(parsed.lifetimeKwh !== undefined ? { lifetimeKwh: parsed.lifetimeKwh } : {}),
        hasSmartMeter: parsed.hasSmartMeter,
        syncedAtIso: stamp.iso,
        syncedAtIst: stamp.ist,
        statusNote: `${parsed.summaryNote} · ${check.url.hostname}`,
      },
    });
  } catch (err) {
    const rawMsg = err instanceof Error ? err.message : 'Bridge request failed.';
    const friendly = /redirect/i.test(rawMsg)
      ? 'Bridge URL redirected to another address. Please enter the final direct HTTPS URL.'
      : /timeout|abort/i.test(rawMsg)
        ? 'Bridge URL timed out after 8 seconds. Check that your Home Assistant or solar bridge tunnel is online.'
        : `Could not reach HTTPS bridge: ${rawMsg}`;
    res.status(502).json({ ok: false, brand, error: friendly });
  }
}

async function handleInverterBridgePing(req: express.Request, res: express.Response) {
  const body = req.body || {};
  const bridgeUrlRaw = String(body.bridgeUrl || '').trim();
  const username = typeof body.username === 'string' ? body.username.trim().slice(0, 120) : '';
  const password = typeof body.password === 'string' ? body.password.slice(0, 200) : '';

  const check = await validatePublicHttpsBridgeUrl(bridgeUrlRaw);
  if (!check.ok) {
    res.status(400).json({ ok: false, reachable: false, latencyMs: null, error: check.error });
    return;
  }

  const headers: Record<string, string> = {
    Accept: 'application/json, text/html, text/plain;q=0.9, */*;q=0.5',
    'User-Agent': 'SolarPlannerBridgePing/1.0',
  };

  if (username) {
    const encoded = Buffer.from(`${username}:${password}`, 'utf8').toString('base64');
    headers.Authorization = `Basic ${encoded}`;
  }

  const startedAt = performance.now();
  try {
    let resp = await fetch(check.url.toString(), {
      method: 'HEAD',
      headers,
      redirect: 'error',
      signal: AbortSignal.timeout(5000),
    });

    // Some bridges (or Solis proxies) reject HEAD with 405/501; fall back to a lightweight GET
    if (resp.status === 405 || resp.status === 501) {
      resp = await fetch(check.url.toString(), {
        method: 'GET',
        headers,
        redirect: 'error',
        signal: AbortSignal.timeout(5000),
      });
    }

    const latencyMs = Math.max(1, Math.round(performance.now() - startedAt));
    try {
      await resp.body?.cancel();
    } catch {
      // Ignore stream cancellation edge cases
    }

    const authRequired = resp.status === 401 || resp.status === 403;
    const reachable = resp.ok || authRequired;

    res.json({
      ok: reachable,
      reachable,
      statusCode: resp.status,
      authRequired,
      latencyMs,
      hostname: check.url.hostname,
      detail: authRequired
        ? `Bridge ${check.url.hostname} responded (${latencyMs} ms), but requires logger/bridge login credentials.`
        : reachable
          ? `Bridge ${check.url.hostname} is reachable (${latencyMs} ms).`
          : `Bridge ${check.url.hostname} responded with HTTP ${resp.status}.`,
    });
  } catch (err) {
    const latencyMs = Math.max(1, Math.round(performance.now() - startedAt));
    const rawMsg = err instanceof Error ? err.message : 'Ping failed.';
    const friendly = /redirect/i.test(rawMsg)
      ? 'Bridge URL redirected to another host. Enter the final direct HTTPS URL.'
      : /timeout|abort/i.test(rawMsg)
        ? 'Bridge ping timed out after 5 seconds. Verify your tunnel or Home Assistant instance is online.'
        : `Could not reach HTTPS bridge: ${rawMsg}`;
    res.status(502).json({
      ok: false,
      reachable: false,
      latencyMs,
      error: friendly,
    });
  }
}

const ALLOWED_AI_IMAGE_MIMES = new Set(['image/jpeg', 'image/png', 'image/webp']);
const MAX_AI_PHOTOS = 6;
const MAX_AI_VIDEO_FRAMES = 8;
const MAX_AI_BASE64_CHARS = 2_800_000;

interface IncomingMediaFrame {
  name?: string;
  mimeType?: string;
  dataBase64?: string;
  compassAngleDeg?: number;
  timestampSec?: number;
}

function validateMediaFrameList(
  raw: unknown,
  maxItems: number,
  label: string
): { frames: Array<{ name: string; mimeType: string; dataBase64: string; compassAngleDeg?: number; timestampSec?: number }>; error?: string } {
  if (raw === undefined || raw === null) return { frames: [] };
  if (!Array.isArray(raw)) {
    return { frames: [], error: `${label} must be an array.` };
  }
  if (raw.length > maxItems) {
    return { frames: [], error: `${label} cannot exceed ${maxItems} images.` };
  }
  const out: Array<{ name: string; mimeType: string; dataBase64: string; compassAngleDeg?: number; timestampSec?: number }> = [];
  for (let i = 0; i < raw.length; i++) {
    const item = raw[i] as IncomingMediaFrame;
    if (!item || typeof item !== 'object') {
      return { frames: [], error: `Invalid ${label} item at index ${i}.` };
    }
    const mimeType = typeof item.mimeType === 'string' ? item.mimeType.trim().toLowerCase() : '';
    if (!ALLOWED_AI_IMAGE_MIMES.has(mimeType)) {
      return {
        frames: [],
        error: `Unsupported MIME type in ${label}[${i}]. Allowed: image/jpeg, image/png, image/webp.`,
      };
    }
    const rawB64 = typeof item.dataBase64 === 'string' ? item.dataBase64.trim() : '';
    const cleanedB64 = rawB64.includes(',') ? rawB64.slice(rawB64.indexOf(',') + 1) : rawB64;
    if (!cleanedB64 || cleanedB64.length > MAX_AI_BASE64_CHARS) {
      return {
        frames: [],
        error: `${label}[${i}] image payload is empty or exceeds the 2 MB per-frame limit.`,
      };
    }
    if (!/^[A-Za-z0-9+/=\r\n]+$/.test(cleanedB64)) {
      return { frames: [], error: `${label}[${i}] contains invalid base64 image data.` };
    }
    const compassAngleDeg =
      typeof item.compassAngleDeg === 'number' && Number.isFinite(item.compassAngleDeg)
        ? ((item.compassAngleDeg % 360) + 360) % 360
        : undefined;
    const timestampSec =
      typeof item.timestampSec === 'number' && Number.isFinite(item.timestampSec) && item.timestampSec >= 0
        ? Number(item.timestampSec.toFixed(1))
        : undefined;
    out.push({
      name: typeof item.name === 'string' ? item.name.slice(0, 120) : `${label}-${i + 1}`,
      mimeType,
      dataBase64: cleanedB64.replace(/\s+/g, ''),
      compassAngleDeg,
      timestampSec,
    });
  }
  return { frames: out };
}

function clampFinite(val: unknown, min: number, max: number, fallback: number): number {
  const n = typeof val === 'number' ? val : Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(min, Math.min(max, n));
}

async function handleSolarSiteAiAnalysis(req: express.Request, res: express.Response) {
  const apiKey = (process.env.GEMINI_API_KEY || '').trim();
  if (!apiKey) {
    res.status(503).json({
      ok: false,
      error:
        'Gemini Vision API key (GEMINI_API_KEY) is not configured on the server. Add GEMINI_API_KEY in server environment variables to run AI photo & 360° video analysis.',
    });
    return;
  }

  const body = req.body && typeof req.body === 'object' ? req.body : {};
  const latitude = Number(body.latitude);
  const longitude = Number(body.longitude);
  if (!Number.isFinite(latitude) || Math.abs(latitude) > 90 || !Number.isFinite(longitude) || Math.abs(longitude) > 180) {
    res.status(400).json({ ok: false, error: 'Valid latitude (-90..90) and longitude (-180..180) are required.' });
    return;
  }

  const photosCheck = validateMediaFrameList(body.sitePhotos, MAX_AI_PHOTOS, 'sitePhotos');
  if (photosCheck.error) {
    res.status(400).json({ ok: false, error: photosCheck.error });
    return;
  }
  const videoCheck = validateMediaFrameList(body.video360Frames, MAX_AI_VIDEO_FRAMES, 'video360Frames');
  if (videoCheck.error) {
    res.status(400).json({ ok: false, error: videoCheck.error });
    return;
  }

  if (photosCheck.frames.length === 0 && videoCheck.frames.length === 0) {
    res.status(400).json({
      ok: false,
      error: 'Upload at least one site rooftop photo or 360° surrounding video before running AI analysis.',
    });
    return;
  }

  const locationName =
    typeof body.locationName === 'string' && body.locationName.trim()
      ? body.locationName.trim().slice(0, 140)
      : `${latitude.toFixed(4)}, ${longitude.toFixed(4)}`;
  const siteNotes =
    typeof body.siteNotes === 'string' ? body.siteNotes.trim().slice(0, 600) : '';
  const moduleWp = clampFinite(body.moduleWp, 300, 750, 550);
  const hintLengthM = clampFinite(body.currentRoofLengthM, 4, 120, 14);
  const hintWidthM = clampFinite(body.currentRoofWidthM, 4, 120, 12);
  const hintBuildingHeightM = clampFinite(body.currentBuildingHeightM, 2.5, 60, 6);

  const optimalAzimuthDefault = latitude >= 0 ? 180 : 0;
  const optimalTiltDefault = Math.max(8, Math.min(35, Math.round(Math.abs(latitude) * 0.9)));

  const promptParts: Array<{ text: string } | { inlineData: { mimeType: string; data: string } }> = [
    {
      text: [
        'You are a senior Solar PV Structural, Layout & Shading Engineer inspecting real site photographs and 360-degree surrounding horizon video keyframes.',
        `Site Location: ${locationName} (Latitude ${latitude.toFixed(5)}°, Longitude ${longitude.toFixed(5)}°).`,
        `Target PV Module: ${moduleWp} Wp Mono-PERC/TOPCon (~2.28 m × 1.13 m).`,
        `Current reference dimensions (refine based on visual cues like doors ~2.1m, parapet ~1.0m, floor height ~3.1m, water tanks ~1.4m): Length ~${hintLengthM} m, Width ~${hintWidthM} m, Building Height ~${hintBuildingHeightM} m.`,
        siteNotes ? `Surveyor Notes: ${siteNotes}` : '',
        'Tasks:',
        '1) Analyze the ROOFTOP SITE PHOTOS to determine roof type (rcc_flat, gabled, or shed_slope), realistic roof length (East-West, m), roof width (North-South, m), building height (m), parapet wall height (m), usable unobstructed area %, and best mounting structure style (low_rise, elevated_pergola, pitched_flush, or tiered_split).',
        '2) Detect all ROOFTOP OBSTRUCTIONS visible in the photos (overhead water tanks, stairhead/mumty rooms, AC condensers, elevator shafts, chimneys, pergolas) AND all SURROUNDING HORIZON OBSTRUCTIONS visible in the 360-degree video frames (adjacent taller buildings, trees, communication towers, electric poles) with realistic height (m above roof deck for rooftop items, or total height above ground for nearby buildings/trees), width/depth (m), distance from roof center (m), and compass bearing (0°=N, 90°=E, 180°=S, 270°=W).',
        '3) Propose 1 to 3 optimal unobstructed PV panel placement zones (centerX East+/West- in meters, centerY North+/South- in meters, widthM, depthM, panelRows, panelCols) that fit cleanly inside the roof perimeter setback while avoiding the detected rooftop obstacles and minimizing shading from surrounding buildings.',
        `4) Provide 4 to 6 concise, site-specific installation & structural engineering recommendations for plant execution (mounting structure anchoring, waterproofing, setback clearance, string routing, earthing). Optimal azimuth for this hemisphere is ~${optimalAzimuthDefault}° and tilt ~${optimalTiltDefault}°.`,
        'Return ONLY valid JSON matching the exact schema.',
      ]
        .filter(Boolean)
        .join('\n'),
    },
  ];

  photosCheck.frames.forEach((photo, idx) => {
    promptParts.push({
      text: `SITE ROOFTOP PHOTO ${idx + 1} (${photo.name}): inspect roof geometry, surface, parapet, and rooftop obstacles.`,
    });
    promptParts.push({
      inlineData: { mimeType: photo.mimeType, data: photo.dataBase64 },
    });
  });

  videoCheck.frames.forEach((frame, idx) => {
    const dirLabel =
      frame.compassAngleDeg !== undefined
        ? `approx compass heading ${Math.round(frame.compassAngleDeg)}°`
        : `sweep frame ${idx + 1} of ${videoCheck.frames.length}`;
    const timeLabel = frame.timestampSec !== undefined ? ` at t=${frame.timestampSec}s` : '';
    promptParts.push({
      text: `360° SURROUNDING VIDEO FRAME ${idx + 1} (${dirLabel}${timeLabel}): identify surrounding taller buildings, trees, towers, and skyline shading obstructions in this direction.`,
    });
    promptParts.push({
      inlineData: { mimeType: frame.mimeType, data: frame.dataBase64 },
    });
  });

  try {
    const ai = new GoogleGenAI({
      apiKey,
      httpOptions: {
        headers: {
          'User-Agent': 'aistudio-build',
        },
      },
    });

    const responseSchema = {
      type: Type.OBJECT,
      properties: {
        roofSummary: {
          type: Type.OBJECT,
          properties: {
            roofStructureType: {
              type: Type.STRING,
              description: 'One of: rcc_flat, gabled, shed_slope',
            },
            estimatedLengthM: { type: Type.NUMBER },
            estimatedWidthM: { type: Type.NUMBER },
            buildingHeightM: { type: Type.NUMBER },
            parapetHeightM: { type: Type.NUMBER },
            usableAreaPct: { type: Type.NUMBER },
            recommendedMmsStyle: {
              type: Type.STRING,
              description: 'One of: low_rise, elevated_pergola, pitched_flush, tiered_split',
            },
            recommendedTiltDeg: { type: Type.NUMBER },
            recommendedAzimuthDeg: { type: Type.NUMBER },
            surfaceCondition: { type: Type.STRING },
            confidenceNotes: { type: Type.STRING },
          },
          required: [
            'roofStructureType',
            'estimatedLengthM',
            'estimatedWidthM',
            'buildingHeightM',
            'parapetHeightM',
            'usableAreaPct',
            'recommendedMmsStyle',
            'recommendedTiltDeg',
            'recommendedAzimuthDeg',
            'surfaceCondition',
            'confidenceNotes',
          ],
        },
        detectedObstacles: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              name: { type: Type.STRING },
              category: {
                type: Type.STRING,
                description: 'One of: Building, Tree, Parapet, Water Tank, Chimney, Pole',
              },
              shape: {
                type: Type.STRING,
                description: 'One of: box, cylinder, tree',
              },
              heightM: { type: Type.NUMBER },
              widthM: { type: Type.NUMBER },
              depthM: { type: Type.NUMBER },
              distanceM: { type: Type.NUMBER },
              bearingDeg: { type: Type.NUMBER },
              source: {
                type: Type.STRING,
                description: 'Either rooftop_photo or video_360',
              },
              shadingRisk: {
                type: Type.STRING,
                description: 'One of: low, medium, high',
              },
              note: { type: Type.STRING },
            },
            required: [
              'name',
              'category',
              'shape',
              'heightM',
              'widthM',
              'depthM',
              'distanceM',
              'bearingDeg',
              'source',
              'shadingRisk',
              'note',
            ],
          },
        },
        recommendedZones: {
          type: Type.ARRAY,
          items: {
            type: Type.OBJECT,
            properties: {
              name: { type: Type.STRING },
              centerX: { type: Type.NUMBER },
              centerY: { type: Type.NUMBER },
              widthM: { type: Type.NUMBER },
              depthM: { type: Type.NUMBER },
              panelRows: { type: Type.INTEGER },
              panelCols: { type: Type.INTEGER },
              orientation: {
                type: Type.STRING,
                description: 'Either portrait or landscape',
              },
              reason: { type: Type.STRING },
            },
            required: [
              'name',
              'centerX',
              'centerY',
              'widthM',
              'depthM',
              'panelRows',
              'panelCols',
              'orientation',
              'reason',
            ],
          },
        },
        installationPlan: {
          type: Type.ARRAY,
          items: { type: Type.STRING },
        },
      },
      required: [
        'roofSummary',
        'detectedObstacles',
        'recommendedZones',
        'installationPlan',
      ],
    };

    const attempts: Array<{
      model: string;
      thinkingLevel?: ThinkingLevel;
      timeoutMs: number;
    }> = [
      { model: 'gemini-4-hydrogen', thinkingLevel: ThinkingLevel.LOW, timeoutMs: 22000 },
      { model: 'gemini-3.1-flash-lite', thinkingLevel: undefined, timeoutMs: 16000 },
    ];

    let rawText = '';
    let modelUsed = 'gemini-4-hydrogen';
    let lastErrMsg = '';

    for (const attempt of attempts) {
      try {
        const response = await Promise.race([
          ai.models.generateContent({
            model: attempt.model,
            contents: [{ role: 'user', parts: promptParts }],
            config: {
              ...(attempt.thinkingLevel
                ? { thinkingConfig: { thinkingLevel: attempt.thinkingLevel } }
                : {}),
              responseMimeType: 'application/json',
              responseSchema,
            },
          }),
          new Promise<never>((_, reject) =>
            setTimeout(
              () => reject(new Error(`Vision request timed out after ${Math.round(attempt.timeoutMs / 1000)}s`)),
              attempt.timeoutMs
            )
          ),
        ]);

        let candidateText = (response.text || '').trim();
        if (!candidateText) {
          const partsOut = response.candidates?.[0]?.content?.parts;
          if (Array.isArray(partsOut)) {
            candidateText = partsOut
              .filter(
                (p) =>
                  typeof (p as { text?: string; thought?: boolean }).text === 'string' &&
                  !(p as { thought?: boolean }).thought
              )
              .map((p) => (p as { text: string }).text)
              .join('')
              .trim();
          }
        }

        if (candidateText.length > 2) {
          rawText = candidateText;
          modelUsed = attempt.model;
          break;
        }
        lastErrMsg = `${attempt.model} returned empty output`;
      } catch (err) {
        lastErrMsg = err instanceof Error ? err.message : String(err);
        console.warn(`[solar-ai/analyze-site] ${attempt.model} attempt failed:`, lastErrMsg);
      }
    }

    if (!rawText) {
      res.status(502).json({
        ok: false,
        error: lastErrMsg
          ? `Gemini AI could not complete analysis (${lastErrMsg.slice(0, 160)}). Please retry with clearer photos.`
          : 'Gemini returned an empty response while analyzing site media. Please retry.',
      });
      return;
    }

    let parsed: Record<string, unknown>;
    try {
      parsed = JSON.parse(rawText) as Record<string, unknown>;
    } catch {
      const jsonMatch = rawText.match(/\{[\s\S]*\}/);
      if (!jsonMatch) {
        res.status(502).json({
          ok: false,
          error: 'Gemini response could not be parsed as structured JSON. Please retry.',
        });
        return;
      }
      parsed = JSON.parse(jsonMatch[0]) as Record<string, unknown>;
    }

    const rawSummary = (parsed.roofSummary || {}) as Record<string, unknown>;
    const roofStructureType =
      rawSummary.roofStructureType === 'gabled' || rawSummary.roofStructureType === 'shed_slope'
        ? rawSummary.roofStructureType
        : 'rcc_flat';
    const recommendedMmsStyle =
      rawSummary.recommendedMmsStyle === 'elevated_pergola' ||
      rawSummary.recommendedMmsStyle === 'pitched_flush' ||
      rawSummary.recommendedMmsStyle === 'tiered_split'
        ? rawSummary.recommendedMmsStyle
        : 'low_rise';

    const estimatedLengthM = Number(clampFinite(rawSummary.estimatedLengthM, 4.5, 90, hintLengthM).toFixed(1));
    const estimatedWidthM = Number(clampFinite(rawSummary.estimatedWidthM, 4.0, 90, hintWidthM).toFixed(1));
    const buildingHeightM = Number(clampFinite(rawSummary.buildingHeightM, 2.8, 48, hintBuildingHeightM).toFixed(1));
    const parapetHeightM = Number(clampFinite(rawSummary.parapetHeightM, 0, 2.5, 1.0).toFixed(2));
    const usableAreaPct = Math.round(clampFinite(rawSummary.usableAreaPct, 25, 92, 68));
    const recommendedTiltDeg = Math.round(clampFinite(rawSummary.recommendedTiltDeg, 5, 40, optimalTiltDefault));
    const recommendedAzimuthDeg = Math.round(clampFinite(rawSummary.recommendedAzimuthDeg, 0, 359, optimalAzimuthDefault));

    const validCategories = new Set(['Building', 'Tree', 'Parapet', 'Water Tank', 'Chimney', 'Pole']);
    const validShapes = new Set(['box', 'cylinder', 'tree']);

    const rawObstacles = Array.isArray(parsed.detectedObstacles) ? parsed.detectedObstacles : [];
    const detectedObstacles = rawObstacles.slice(0, 14).map((o: unknown, idx: number) => {
      const obj = (o && typeof o === 'object' ? o : {}) as Record<string, unknown>;
      const cat = typeof obj.category === 'string' && validCategories.has(obj.category)
        ? obj.category
        : 'Building';
      const shape = typeof obj.shape === 'string' && validShapes.has(obj.shape)
        ? obj.shape
        : cat === 'Tree'
          ? 'tree'
          : cat === 'Water Tank' || cat === 'Pole'
            ? 'cylinder'
            : 'box';
      const source = obj.source === 'video_360' ? 'video_360' : 'rooftop_photo';
      const shadingRisk =
        obj.shadingRisk === 'high' || obj.shadingRisk === 'medium' ? obj.shadingRisk : 'low';
      return {
        name:
          typeof obj.name === 'string' && obj.name.trim()
            ? obj.name.trim().slice(0, 80)
            : `${cat} ${idx + 1}`,
        category: cat,
        shape,
        heightM: Number(clampFinite(obj.heightM, 0.5, 45, source === 'video_360' ? 9 : 2.2).toFixed(1)),
        widthM: Number(clampFinite(obj.widthM, 0.4, 30, source === 'video_360' ? 6 : 1.8).toFixed(1)),
        depthM: Number(clampFinite(obj.depthM, 0.4, 30, source === 'video_360' ? 5 : 1.8).toFixed(1)),
        distanceM: Number(clampFinite(obj.distanceM, 0.8, 45, source === 'video_360' ? 12 : 3.5).toFixed(1)),
        bearingDeg: Math.round(((clampFinite(obj.bearingDeg, -360, 720, 180) % 360) + 360) % 360),
        source,
        shadingRisk,
        note: typeof obj.note === 'string' ? obj.note.trim().slice(0, 280) : '',
      };
    });

    const rawZones = Array.isArray(parsed.recommendedZones) ? parsed.recommendedZones : [];
    const recommendedZones = rawZones.slice(0, 4).map((z: unknown, idx: number) => {
      const obj = (z && typeof z === 'object' ? z : {}) as Record<string, unknown>;
      const maxHalfX = Math.max(1.5, estimatedLengthM * 0.42);
      const maxHalfY = Math.max(1.5, estimatedWidthM * 0.42);
      const widthM = Number(clampFinite(obj.widthM, 2.2, Math.max(2.5, estimatedLengthM - 1.2), Math.max(3.5, estimatedLengthM * 0.65)).toFixed(1));
      const depthM = Number(clampFinite(obj.depthM, 2.0, Math.max(2.2, estimatedWidthM - 1.2), Math.max(3.0, estimatedWidthM * 0.58)).toFixed(1));
      const panelCols = Math.max(1, Math.min(30, Math.round(clampFinite(obj.panelCols, 1, 30, Math.max(2, Math.floor(widthM / 1.18))))));
      const panelRows = Math.max(1, Math.min(16, Math.round(clampFinite(obj.panelRows, 1, 16, Math.max(1, Math.floor(depthM / 2.5))))));
      return {
        name:
          typeof obj.name === 'string' && obj.name.trim()
            ? obj.name.trim().slice(0, 64)
            : `PV Array Zone ${idx + 1}`,
        centerX: Number(clampFinite(obj.centerX, -maxHalfX, maxHalfX, 0).toFixed(2)),
        centerY: Number(clampFinite(obj.centerY, -maxHalfY, maxHalfY, 0).toFixed(2)),
        widthM,
        depthM,
        panelRows,
        panelCols,
        orientation: obj.orientation === 'landscape' ? 'landscape' : 'portrait',
        reason: typeof obj.reason === 'string' ? obj.reason.trim().slice(0, 320) : 'Unobstructed high-irradiance rooftop zone.',
      };
    });

    // Guarantee at least one properly sized array zone derived from the AI-detected roof dimensions
    if (recommendedZones.length === 0) {
      const zW = Number(Math.max(2.4, estimatedLengthM - 1.6).toFixed(1));
      const zD = Number(Math.max(2.3, estimatedWidthM - 1.6).toFixed(1));
      recommendedZones.push({
        name: 'Primary Unobstructed Array Zone',
        centerX: 0,
        centerY: 0,
        widthM: zW,
        depthM: zD,
        panelRows: Math.max(1, Math.floor(zD / 2.5)),
        panelCols: Math.max(2, Math.floor(zW / 1.18)),
        orientation: 'portrait',
        reason: 'Auto-fitted inside detected roof span with 0.8 m perimeter setback.',
      });
    }

    const installationPlan = Array.isArray(parsed.installationPlan)
      ? parsed.installationPlan
          .filter((s): s is string => typeof s === 'string' && s.trim().length > 0)
          .slice(0, 8)
          .map((s) => s.trim().slice(0, 360))
      : [];

    res.json({
      ok: true,
      model: modelUsed,
      analyzedCounts: {
        photos: photosCheck.frames.length,
        video360Frames: videoCheck.frames.length,
      },
      analysis: {
        roofSummary: {
          roofStructureType,
          estimatedLengthM,
          estimatedWidthM,
          buildingHeightM,
          parapetHeightM,
          usableAreaPct,
          recommendedMmsStyle,
          recommendedTiltDeg,
          recommendedAzimuthDeg,
          surfaceCondition:
            typeof rawSummary.surfaceCondition === 'string'
              ? rawSummary.surfaceCondition.trim().slice(0, 320)
              : 'RCC / standard rooftop deck',
          confidenceNotes:
            typeof rawSummary.confidenceNotes === 'string'
              ? rawSummary.confidenceNotes.trim().slice(0, 500)
              : 'Estimated visually from uploaded site imagery; verify key spans on-site.',
        },
        detectedObstacles,
        recommendedZones,
        installationPlan,
      },
    });
  } catch (err) {
    console.error('[solar-ai/analyze-site] Gemini analysis failed:', err);
    const msg = err instanceof Error ? err.message : 'Unexpected AI vision error.';
    res.status(502).json({
      ok: false,
      error: `Gemini site analysis failed: ${msg}`,
    });
  }
}

function resolveServerListenOptions(): { port: number; host: string } {
  const args = process.argv.slice(2);
  let cliPort: number | undefined;
  let cliHost: string | undefined;

  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '--port' && args[i + 1]) {
      const parsed = Number(args[i + 1]);
      if (Number.isFinite(parsed) && parsed > 0) cliPort = parsed;
      i++;
    } else if (arg.startsWith('--port=')) {
      const parsed = Number(arg.slice('--port='.length));
      if (Number.isFinite(parsed) && parsed > 0) cliPort = parsed;
    } else if (arg === '--host' && args[i + 1]) {
      cliHost = args[i + 1];
      i++;
    } else if (arg.startsWith('--host=')) {
      cliHost = arg.slice('--host='.length);
    }
  }

  return {
    port: cliPort || PORT,
    host: cliHost || process.env.HOST || '0.0.0.0',
  };
}

async function startServer() {
  const app = express();
  app.set('trust proxy', true);
  // Higher JSON payload cap strictly scoped to multimodal rooftop photo & 360° video frame AI analysis
  app.use('/api/solar-ai/analyze-site', express.json({ limit: '24mb' }));
  app.use('/api/roof/ai-site-survey', express.json({ limit: '24mb' }));
  app.use('/api/media/cache', express.json({ limit: '12mb' }));
  app.use(express.json({ limit: '8mb' }));

  // Origin-validated CORS middleware for /api/* proxy endpoints (USC DISCOM, Tariff, Maps, Inverter)
  const configuredOrigins = new Set<string>([
    'http://localhost:3000',
    'http://127.0.0.1:3000',
    'http://localhost:5173',
    'http://127.0.0.1:5173',
  ]);
  const addConfiguredOrigin = (raw?: string) => {
    if (!raw) return;
    for (const part of raw.split(',')) {
      const trimmed = part.trim();
      if (!trimmed) continue;
      try {
        configuredOrigins.add(new URL(trimmed).origin);
      } catch {
        // Ignore malformed origin entries
      }
    }
  };
  addConfiguredOrigin(process.env.APP_URL);
  addConfiguredOrigin(process.env.RENDER_EXTERNAL_URL);
  addConfiguredOrigin(process.env.ALLOWED_ORIGINS);

  app.use('/api', (req, res, next) => {
    const reqOrigin = req.headers.origin;
    if (typeof reqOrigin === 'string' && reqOrigin.length > 0) {
      const host = req.get('host');
      const sameOrigin = host ? `${req.protocol}://${host}` : '';
      const sameOriginHttps = host ? `https://${host}` : '';
      const isLocalOrCapacitorOrigin =
        /^https?:\/\/(localhost|127\.0\.0\.1|192\.168\.\d{1,3}\.\d{1,3}|10\.\d{1,3}\.\d{1,3}\.\d{1,3})(:\d+)?$/i.test(
          reqOrigin
        ) ||
        reqOrigin === 'capacitor://localhost' ||
        /^https:\/\/[a-z0-9-]+\.run\.app$/i.test(reqOrigin);
      const allowAllCors = (process.env.ALLOWED_ORIGINS || '*').trim() === '*';
      const isFlutterHostedOrigin =
        /^https:\/\/[a-z0-9-]+\.(github\.io|onrender\.com|web\.app|firebaseapp\.com|pages\.dev|vercel\.app)$/i.test(
          reqOrigin
        );
      if (
        allowAllCors ||
        reqOrigin === sameOrigin ||
        reqOrigin === sameOriginHttps ||
        configuredOrigins.has(reqOrigin) ||
        isLocalOrCapacitorOrigin ||
        isFlutterHostedOrigin
      ) {
        res.setHeader('Access-Control-Allow-Origin', reqOrigin);
        res.setHeader('Vary', 'Origin');
        res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PATCH, DELETE, OPTIONS');
        res.setHeader(
          'Access-Control-Allow-Headers',
          'Content-Type, X-Requested-With, Authorization, Accept'
        );
      }
    }
    if (req.method === 'OPTIONS') {
      res.status(204).end();
      return;
    }
    next();
  });

  app.get('/api/health', (_req, res) => {
    const distExists = fs.existsSync(path.resolve(process.cwd(), 'dist', 'index.html'));
    const firebaseConfigExists = fs.existsSync(
      path.resolve(process.cwd(), 'firebase-applet-config.json')
    );
    res.json({
      ok: true,
      status: 'ok',
      service: 'solar-planner-pro-api',
      mode:
        process.env.NODE_ENV === 'production' ||
        process.argv.includes('--prod') ||
        Boolean(process.env.RENDER) ||
        Boolean(process.env.K_SERVICE)
          ? 'production'
          : 'development',
      capabilities: {
        discomLive: true,
        tariffRealtime: true,
        satelliteTiles: true,
        inverterSync: true,
        geminiVisionConfigured: Boolean((process.env.GEMINI_API_KEY || '').trim()),
        mapsKeyConfigured: Boolean(
          (process.env.VITE_GOOGLE_MAPS_API_KEY || process.env.GOOGLE_MAPS_API_KEY || '').trim()
        ),
        firebaseConfigured: firebaseConfigExists,
        productionBundleReady: distExists,
      },
      rollingWindow: computeServerRollingWindow(new Date()),
    });
  });

  // Cached GitHub Releases watcher so all connected Web/Mobile/Desktop clients
  // receive instant notifications when a new build completes without hitting GitHub rate limits.
  const latestReleaseCache = new Map<string, { expiresAt: number; payload: Record<string, unknown> }>();
  const ALLOWED_UPDATE_REPOS = new Set<string>([
    'VEERA0007/SOLAR-PLANNER',
    'VEERA0007/SOLAR-PLANNER-PRO',
  ]);
  app.get('/api/app/latest-release', async (req, res) => {
    const rawRepo = typeof req.query.repo === 'string' ? req.query.repo.trim() : 'VEERA0007/SOLAR-PLANNER-PRO';
    const repo = ALLOWED_UPDATE_REPOS.has(rawRepo) ? rawRepo : 'VEERA0007/SOLAR-PLANNER-PRO';
    const force = req.query.force === '1' || req.query.force === 'true';
    const now = Date.now();
    const cached = latestReleaseCache.get(repo);
    if (!force && cached && cached.expiresAt > now) {
      res.setHeader('Cache-Control', 'no-store');
      res.json(cached.payload);
      return;
    }

    try {
      const headers: Record<string, string> = {
        Accept: 'application/vnd.github+json',
        'User-Agent': 'Solar-Planner-Update-Watcher/1.0',
      };
      const ghToken = (process.env.GITHUB_TOKEN || '').trim();
      if (ghToken) headers.Authorization = `Bearer ${ghToken}`;

      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 8000);
      const ghRes = await fetch(`https://api.github.com/repos/${repo}/releases/latest`, {
        headers,
        signal: controller.signal,
      });
      clearTimeout(timer);

      if (!ghRes.ok) {
        if (cached) {
          res.setHeader('Cache-Control', 'no-store');
          res.json(cached.payload);
          return;
        }
        res.status(ghRes.status === 404 ? 404 : 502).json({
          ok: false,
          repo,
          error: `GitHub release lookup returned HTTP ${ghRes.status}`,
        });
        return;
      }

      const data = (await ghRes.json()) as {
        tag_name?: string;
        name?: string;
        body?: string;
        published_at?: string;
        html_url?: string;
        assets?: Array<{
          name?: string;
          size?: number;
          updated_at?: string;
          browser_download_url?: string;
        }>;
      };

      const tagName = (data.tag_name || '').trim();
      const versionMatch = `${tagName} ${data.name || ''}`.match(/(\d+\.\d+\.\d+)/);
      const version = versionMatch ? versionMatch[1] : tagName.replace(/^v/i, '') || '1.0.0';
      const buildFromNotes = (data.body || '').match(/Build\s*#?(\d+)/i);
      const buildFromTag = tagName.match(/build[-_]?(\d+)$/i) || (data.name || '').match(/build\s*#?(\d+)/i);
      const buildNumber = Number(buildFromNotes?.[1] || buildFromTag?.[1] || 0) || 0;

      const payload: Record<string, unknown> = {
        ok: true,
        repo,
        tagName,
        name: data.name || tagName,
        version,
        buildNumber,
        publishedAtIso: data.published_at || new Date().toISOString(),
        releasePageUrl: data.html_url || `https://github.com/${repo}/releases/latest`,
        body: data.body || '',
        assets: Array.isArray(data.assets)
          ? data.assets.map((a) => ({
              name: a.name || '',
              size: a.size || 0,
              updated_at: a.updated_at || '',
              browser_download_url: a.browser_download_url || '',
            }))
          : [],
        checkedAtIso: new Date().toISOString(),
      };

      latestReleaseCache.set(repo, { expiresAt: now + 60_000, payload });
      res.setHeader('Cache-Control', 'no-store');
      res.json(payload);
    } catch (err) {
      if (cached) {
        res.setHeader('Cache-Control', 'no-store');
        res.json(cached.payload);
        return;
      }
      res.status(502).json({
        ok: false,
        repo,
        error: err instanceof Error ? err.message : 'Unable to query GitHub Releases',
      });
    }
  });

  app.get('/api/tariff/realtime', handleRealtimeTariffLookup);
  app.get('/api/map-tile', handleMapTileProxy);
  app.get('/api/map/imagery-metadata', handleMapImageryMetadata);
  app.get('/api/osm-buildings', handleOsmBuildingsLookup);
  app.post('/api/map/auto-detect-roof', handleAutoDetectRoof);
  app.post('/api/roof/ai-site-survey', handleRoofAiSiteSurvey);
  app.post('/api/solar-ai/analyze-site', handleSolarSiteAiAnalysis);
  app.get('/api/solar/nasa-power', handleNasaPowerSolarLookup);
  app.get('/api/inverter/providers', (_req, res) => {
    res.json({ ok: true, providers: getServerInverterCatalog() });
  });
  app.post('/api/inverter/sync', handleInverterSync);
  app.post('/api/inverter/portal-sync', handleInverterPortalSync);
  app.post('/api/inverter/portal-ping', handleInverterPortalPing);
  app.post('/api/inverter/bridge-sync', handleInverterBridgeSync);
  app.post('/api/inverter/bridge-ping', handleInverterBridgePing);

  app.post('/api/utility/captcha', async (_req, res) => {
    const challenge = await generateTgspdclCaptcha();
    if (!challenge) {
      res.status(502).json({
        ok: false,
        error: 'Could not load CAPTCHA from TGSPDCL portal. Please retry.',
      });
      return;
    }
    res.json({ ok: true, ...challenge });
  });

  app.post('/api/utility/service-usage', handleServiceUsageLookup);
  app.post('/api/discom/lookup', handleServiceUsageLookup);

  registerLocalDirectoryRoutes(app, PORT);
  registerServerExcelVaultRoutes(app);
  registerLocalSyncRoutes(app, PORT);
  registerMediaAndOrgSyncRoutes(app);
  registerFirebaseAuthBridgeRoutes(app);

  // Companion route aliases for Flutter clients
  app.get('/api/inverters/providers', (_req, res) => {
    res.json({ ok: true, providers: getServerInverterCatalog() });
  });
  app.post('/api/ai/roof-survey', handleRoofAiSiteSurvey);
  app.get('/api/maps/auto-detect-roof', (req, res) => {
    req.body = {
      lat: Number(req.query.lat),
      lng: Number(req.query.lng),
    };
    return handleAutoDetectRoof(req, res);
  });

  // Lightweight Flutter Admin Portal directory sync store (data/flutter-directory.json)
  const flutterDirPath = path.resolve(process.env.SOLAR_DATA_DIR?.trim() || path.resolve(process.cwd(), 'data'), 'flutter-directory.json');
  const readFlutterDirectory = (): Array<Record<string, unknown>> => {
    try {
      if (!fs.existsSync(flutterDirPath)) return [];
      const raw = JSON.parse(fs.readFileSync(flutterDirPath, 'utf8'));
      return Array.isArray(raw) ? raw : [];
    } catch {
      return [];
    }
  };
  const writeFlutterDirectory = (rows: Array<Record<string, unknown>>) => {
    fs.mkdirSync(path.dirname(flutterDirPath), { recursive: true });
    fs.writeFileSync(flutterDirPath, JSON.stringify(rows, null, 2), 'utf8');
  };

  app.get('/api/local-directory', (_req, res) => {
    res.json({ ok: true, accounts: readFlutterDirectory() });
  });
  app.post('/api/local-directory/accounts', (req, res) => {
    const body = (req.body && typeof req.body === 'object' ? req.body : {}) as Record<string, unknown>;
    const mobile = String(body.mobile || '').replace(/\D/g, '');
    if (mobile.length !== 10) {
      res.status(400).json({ ok: false, error: 'Valid 10-digit mobile number is required.' });
      return;
    }
    const id = String(body.id || `${String(body.role || 'customer')}_${mobile}`);
    const entry = { ...body, id, mobile, updatedAt: new Date().toISOString() };
    const rows = readFlutterDirectory();
    const idx = rows.findIndex((r) => String(r.id) === id || String(r.mobile) === mobile);
    if (idx >= 0) rows[idx] = entry;
    else rows.unshift(entry);
    writeFlutterDirectory(rows);
    res.json({ ok: true, account: entry, total: rows.length });
  });
  app.delete('/api/local-directory/accounts/:id', (req, res) => {
    const target = decodeURIComponent(String(req.params.id || '')).trim();
    const rows = readFlutterDirectory();
    const next = rows.filter((r) => String(r.id) !== target && String(r.mobile) !== target);
    writeFlutterDirectory(next);
    res.json({ ok: true, removed: rows.length - next.length, total: next.length });
  });

  app.use('/api', (_req, res) => {
    res.status(404).json({ ok: false, error: 'API route not found.' });
  });

  // Optional static hosting: drop your compiled Flutter Web build into ./public
  // to serve both the Flutter Web app and all /api/* backend routes from one port.
  const publicDir = path.resolve(process.cwd(), 'public');
  const hasPublicIndex = fs.existsSync(path.join(publicDir, 'index.html'));
  if (hasPublicIndex) {
    app.use(
      express.static(publicDir, {
        setHeaders: (res, filePath) => {
          if (filePath.endsWith('index.html') || filePath.endsWith('flutter_service_worker.js')) {
            res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
          }
        },
      }),
    );
    app.get('*', (_req, res) => {
      res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
      res.sendFile(path.join(publicDir, 'index.html'));
    });
  } else {
    app.get('/', (_req, res) => {
      res.json({
        ok: true,
        service: 'Solar Planner Pro Standalone API Server',
        health: '/api/health',
        endpoints: [
          'GET  /api/health',
          'POST /api/utility/service-usage  (LT & HT DISCOM Bill Fetch)',
          'POST /api/utility/captcha        (TGSPDCL Live CAPTCHA)',
          'GET  /api/tariff/realtime',
          'GET  /api/solar/nasa-power',
          'POST /api/map/auto-detect-roof',
          'POST /api/roof/ai-site-survey',
          'GET  /api/inverter/providers',
          'POST /api/inverter/sync',
          'POST /api/inverter/portal-sync',
          'GET  /api/local-directory',
          'POST /api/org-sync/push',
          'GET  /api/org-sync/snapshot',
          'POST /api/media/cache',
          'GET  /firebase-auth-bridge      (Google Sign-In for Firebase Cloud Sync)',
        ],
      });
    });
  }

  const storageDirs = bootstrapProStorageFolders();
  const { port, host } = resolveServerListenOptions();
  const httpServer = app.listen(port, host, () => {
    console.log(`SOLAR PLANNER PRO Server running on http://${host}:${port}`);
    console.log(`Primary Data Folder : ${storageDirs.primaryDir}`);
    console.log(`Image Cache Folder  : ${storageDirs.primaryMediaDir}`);
    if (storageDirs.mirrorDir) {
      console.log(`Backup Mirror Folder: ${storageDirs.mirrorDir}`);
    }
  });

  httpServer.on('error', (err) => {
    console.error('Failed to bind server:', err);
    process.exit(1);
  });

  const shutdown = () => {
    httpServer.close(() => {
      process.exit(0);
    });
  };
  process.once('SIGTERM', shutdown);
  process.once('SIGINT', shutdown);
}

startServer().catch((err) => {
  console.error('Fatal server startup error:', err);
  process.exit(1);
});
