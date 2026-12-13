import crypto from 'crypto';
import type express from 'express';
import type {
  CloudInverterSyncResponse,
  DiscoveredCloudPlant,
  InverterBrandId,
  InverterExtendedTelemetry,
  InverterPvStringReading,
} from '../types/inverter.ts';

type CloudPortalBrand = 'soliscloud' | 'polycab';

const CLOUD_PORTAL_BRANDS: CloudPortalBrand[] = ['soliscloud', 'polycab'];

const BROWSER_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

// Strict outbound HTTPS allowlist for official manufacturer cloud monitoring portals (prevents SSRF)
const ALLOWED_PORTAL_HOST_SUFFIXES = [
  'soliscloud.com',
  'ginlong.com',
  'polycabmonitoring.com',
];

function assertAllowedPortalUrl(rawUrl: string): string {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    throw new Error('Blocked malformed cloud portal URL.');
  }
  if (parsed.protocol !== 'https:') {
    throw new Error('Cloud portal requests must strictly use HTTPS.');
  }
  const host = parsed.hostname.toLowerCase();
  const allowed = ALLOWED_PORTAL_HOST_SUFFIXES.some(
    (suffix) => host === suffix || host.endsWith(`.${suffix}`)
  );
  if (!allowed) {
    throw new Error(`Blocked unverified portal host "${host}".`);
  }
  if (parsed.username || parsed.password) {
    throw new Error('Credentials must not be embedded in URLs.');
  }
  return parsed.toString();
}

async function portalFetch(
  rawUrl: string,
  init: RequestInit = {},
  timeoutMs = 10_000
): Promise<Response> {
  const safeUrl = assertAllowedPortalUrl(rawUrl);
  return fetch(safeUrl, {
    ...init,
    redirect: 'manual',
    signal: AbortSignal.timeout(timeoutMs),
    headers: {
      'User-Agent': BROWSER_UA,
      Accept: 'application/json, text/plain, */*',
      ...(init.headers || {}),
    },
  });
}

function extractSetCookies(resp: Response): string {
  const hdrs = resp.headers as unknown as { getSetCookie?: () => string[] };
  if (typeof hdrs.getSetCookie === 'function') {
    return hdrs
      .getSetCookie()
      .map((c) => c.split(';')[0].trim())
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

function mergeCookieHeader(existing: string, incoming: string): string {
  const map = new Map<string, string>();
  for (const part of `${existing}; ${incoming}`.split(';')) {
    const trimmed = part.trim();
    if (!trimmed) continue;
    const eq = trimmed.indexOf('=');
    if (eq > 0) {
      map.set(trimmed.slice(0, eq).trim(), trimmed.slice(eq + 1).trim());
    }
  }
  return Array.from(map.entries())
    .map(([k, v]) => `${k}=${v}`)
    .join('; ');
}

function toIstStamp(now: Date = new Date()) {
  const fmt = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: true,
  });
  const parts = fmt.formatToParts(now);
  const pick = (t: string) => parts.find((p) => p.type === t)?.value || '';
  const dateKey = `${pick('year')}-${pick('month')}-${pick('day')}`;
  const months = [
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
  const mIdx = Math.max(0, Math.min(11, Number(pick('month')) - 1));
  const ist = `${pick('day')} ${months[mIdx]} ${pick('year')}, ${pick('hour')}:${pick('minute')} ${pick('dayPeriod').toUpperCase()} IST`;
  return { dateKey, iso: now.toISOString(), ist };
}

function numVal(v: unknown): number | undefined {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (typeof v === 'string') {
    const cleaned = v.replace(/,/g, '').replace(/[^0-9.\-+]/g, '').trim();
    if (!cleaned || cleaned === '-' || cleaned === '.') return undefined;
    const n = Number(cleaned);
    if (Number.isFinite(n)) return n;
  }
  return undefined;
}

function pickNum(obj: Record<string, unknown> | null | undefined, keys: string[]): number | undefined {
  if (!obj) return undefined;
  for (const k of keys) {
    if (k in obj) {
      const n = numVal(obj[k]);
      if (n !== undefined) return n;
    }
  }
  return undefined;
}

function pickStr(obj: Record<string, unknown> | null | undefined, keys: string[]): string | undefined {
  if (!obj) return undefined;
  for (const k of keys) {
    const v = obj[k];
    if (typeof v === 'string' && v.trim()) return v.trim();
    if (typeof v === 'number' && Number.isFinite(v)) return String(v);
  }
  return undefined;
}

function normSerial(raw: string | undefined): string {
  return (raw || '').replace(/[^a-zA-Z0-9]/g, '').toUpperCase();
}

function serialsMatch(expected: string | undefined, actual: string | undefined): boolean {
  const a = normSerial(expected);
  const b = normSerial(actual);
  if (!a || !b) return false;
  return a === b || a.includes(b) || b.includes(a);
}

function round2(n: number): number {
  return Number(n.toFixed(2));
}

function toKwSmart(val: number | undefined, unitHint?: string): number | undefined {
  if (val === undefined) return undefined;
  const u = (unitHint || '').trim().toLowerCase();
  if (u === 'kw' || u === 'kwp') return round2(val);
  if (u === 'mw') return round2(val * 1000);
  if (u === 'w' || u === 'va') return round2(val / 1000);
  // Heuristic when unit is absent: residential/commercial inverter power > 45 is typically Watts
  return Math.abs(val) > 45 ? round2(val / 1000) : round2(val);
}

function sanitizeDateKey(raw: string | undefined): string | undefined {
  if (!raw) return undefined;
  const trimmed = raw.trim();
  const iso = trimmed.match(/^(20\d{2})[-/](\d{1,2})[-/](\d{1,2})/);
  if (iso) {
    return `${iso[1]}-${iso[2].padStart(2, '0')}-${iso[3].padStart(2, '0')}`;
  }
  return undefined;
}

function compactExtendedTelemetry(ext: InverterExtendedTelemetry): InverterExtendedTelemetry | undefined {
  const out: InverterExtendedTelemetry = {};
  if (ext.inverterStatus) out.inverterStatus = ext.inverterStatus;
  if (ext.inverterStatusText) out.inverterStatusText = ext.inverterStatusText.slice(0, 60);
  if (ext.inverterModel) out.inverterModel = ext.inverterModel.slice(0, 80);
  if (ext.firmwareVersion) out.firmwareVersion = ext.firmwareVersion.slice(0, 60);
  if (ext.loggerStatus) out.loggerStatus = ext.loggerStatus;
  if (typeof ext.loggerSignalPct === 'number' && Number.isFinite(ext.loggerSignalPct)) {
    out.loggerSignalPct = Math.max(0, Math.min(100, Math.round(ext.loggerSignalPct)));
  }
  if (typeof ext.serialMatchVerified === 'boolean') out.serialMatchVerified = ext.serialMatchVerified;
  if (ext.matchedInverterSerial) out.matchedInverterSerial = ext.matchedInverterSerial.slice(0, 80);
  if (ext.matchedLoggerSerial) out.matchedLoggerSerial = ext.matchedLoggerSerial.slice(0, 80);
  if (typeof ext.inverterTempC === 'number' && Number.isFinite(ext.inverterTempC) && ext.inverterTempC >= -40 && ext.inverterTempC <= 150) {
    out.inverterTempC = Number(ext.inverterTempC.toFixed(1));
  }
  if (typeof ext.gridVoltageV === 'number' && Number.isFinite(ext.gridVoltageV) && ext.gridVoltageV >= 0 && ext.gridVoltageV <= 1000) {
    out.gridVoltageV = Number(ext.gridVoltageV.toFixed(1));
  }
  if (typeof ext.gridVoltageR === 'number' && Number.isFinite(ext.gridVoltageR) && ext.gridVoltageR >= 0 && ext.gridVoltageR <= 1000) {
    out.gridVoltageR = Number(ext.gridVoltageR.toFixed(1));
  }
  if (typeof ext.gridVoltageS === 'number' && Number.isFinite(ext.gridVoltageS) && ext.gridVoltageS >= 0 && ext.gridVoltageS <= 1000) {
    out.gridVoltageS = Number(ext.gridVoltageS.toFixed(1));
  }
  if (typeof ext.gridVoltageT === 'number' && Number.isFinite(ext.gridVoltageT) && ext.gridVoltageT >= 0 && ext.gridVoltageT <= 1000) {
    out.gridVoltageT = Number(ext.gridVoltageT.toFixed(1));
  }
  if (typeof ext.acCurrentA === 'number' && Number.isFinite(ext.acCurrentA) && ext.acCurrentA >= 0 && ext.acCurrentA <= 500) {
    out.acCurrentA = Number(ext.acCurrentA.toFixed(2));
  }
  if (typeof ext.gridFrequencyHz === 'number' && Number.isFinite(ext.gridFrequencyHz) && ext.gridFrequencyHz >= 0 && ext.gridFrequencyHz <= 100) {
    out.gridFrequencyHz = Number(ext.gridFrequencyHz.toFixed(2));
  }
  if (typeof ext.powerFactor === 'number' && Number.isFinite(ext.powerFactor) && ext.powerFactor >= -1 && ext.powerFactor <= 1) {
    out.powerFactor = Number(ext.powerFactor.toFixed(3));
  }
  if (typeof ext.monthGenKwh === 'number' && Number.isFinite(ext.monthGenKwh) && ext.monthGenKwh >= 0) {
    out.monthGenKwh = round2(Math.min(1_000_000, ext.monthGenKwh));
  }
  if (typeof ext.yearGenKwh === 'number' && Number.isFinite(ext.yearGenKwh) && ext.yearGenKwh >= 0) {
    out.yearGenKwh = round2(Math.min(10_000_000, ext.yearGenKwh));
  }
  if (typeof ext.peakPowerKw === 'number' && Number.isFinite(ext.peakPowerKw) && ext.peakPowerKw >= 0) {
    out.peakPowerKw = round2(Math.min(10_000, ext.peakPowerKw));
  }
  if (typeof ext.batterySocPct === 'number' && Number.isFinite(ext.batterySocPct) && ext.batterySocPct >= 0 && ext.batterySocPct <= 100) {
    out.batterySocPct = Math.round(ext.batterySocPct);
  }
  if (typeof ext.batteryPowerKw === 'number' && Number.isFinite(ext.batteryPowerKw) && Math.abs(ext.batteryPowerKw) <= 5000) {
    out.batteryPowerKw = round2(ext.batteryPowerKw);
  }
  if (typeof ext.batteryVoltageV === 'number' && Number.isFinite(ext.batteryVoltageV) && ext.batteryVoltageV >= 0 && ext.batteryVoltageV <= 1200) {
    out.batteryVoltageV = Number(ext.batteryVoltageV.toFixed(1));
  }
  if (typeof ext.batteryTempC === 'number' && Number.isFinite(ext.batteryTempC) && ext.batteryTempC >= -40 && ext.batteryTempC <= 120) {
    out.batteryTempC = Number(ext.batteryTempC.toFixed(1));
  }
  if (typeof ext.todayBatteryChargeKwh === 'number' && Number.isFinite(ext.todayBatteryChargeKwh) && ext.todayBatteryChargeKwh >= 0) {
    out.todayBatteryChargeKwh = round2(Math.min(100_000, ext.todayBatteryChargeKwh));
  }
  if (typeof ext.todayBatteryDischargeKwh === 'number' && Number.isFinite(ext.todayBatteryDischargeKwh) && ext.todayBatteryDischargeKwh >= 0) {
    out.todayBatteryDischargeKwh = round2(Math.min(100_000, ext.todayBatteryDischargeKwh));
  }
  if (Array.isArray(ext.pvStrings) && ext.pvStrings.length > 0) {
    const cleanStrings = ext.pvStrings
      .slice(0, 8)
      .filter((s) => (s.voltageV ?? 0) > 0 || (s.currentA ?? 0) > 0 || (s.powerW ?? 0) > 0)
      .map((s) => ({
        id: String(s.id).slice(0, 12),
        ...(typeof s.voltageV === 'number' && Number.isFinite(s.voltageV)
          ? { voltageV: Number(s.voltageV.toFixed(1)) }
          : {}),
        ...(typeof s.currentA === 'number' && Number.isFinite(s.currentA)
          ? { currentA: Number(s.currentA.toFixed(2)) }
          : {}),
        ...(typeof s.powerW === 'number' && Number.isFinite(s.powerW)
          ? { powerW: Math.round(s.powerW) }
          : {}),
      }));
    if (cleanStrings.length > 0) out.pvStrings = cleanStrings;
  }
  if (ext.faultCode) out.faultCode = ext.faultCode.slice(0, 40);
  if (ext.faultMessage) out.faultMessage = ext.faultMessage.slice(0, 160);
  if (ext.portalRegion) out.portalRegion = ext.portalRegion.slice(0, 40);

  return Object.keys(out).length > 0 ? out : undefined;
}

interface PortalSyncParams {
  authMode?: 'website' | 'api';
  username: string;
  password: string;
  apiKey?: string;
  apiSecret?: string;
  inverterSerial?: string;
  loggerSerial?: string;
  stationId?: string;
  region?: string;
}

// ============================================================================
// 1. SOLISCLOUD (Direct Web Portal Login at www.soliscloud.com + Official API)
// ============================================================================
interface SolisWebClientConfig {
  prefix: string;
  webKey: string;
  version: string;
  fetchedAtMs: number;
}

let solisWebConfigCache: SolisWebClientConfig | null = null;
const SOLIS_WEB_CONFIG_TTL_MS = 12 * 60 * 60 * 1000;

async function getSolisWebClientConfig(forceRefresh = false): Promise<SolisWebClientConfig> {
  if (
    !forceRefresh &&
    solisWebConfigCache &&
    Date.now() - solisWebConfigCache.fetchedAtMs < SOLIS_WEB_CONFIG_TTL_MS
  ) {
    return solisWebConfigCache;
  }

  const loginHtmlResp = await portalFetch('https://www.soliscloud.com/login', {
    method: 'GET',
    headers: { Accept: 'text/html,application/xhtml+xml,*/*' },
  });
  const html = await loginHtmlResp.text();
  const jsMatch = html.match(/https:\/\/ui-cdn\.soliscloud\.com[^"'<>]*?\/index-[A-Za-z0-9_-]+\.js/);
  if (!jsMatch || !jsMatch[0]) {
    throw new Error('Could not load SolisCloud web portal bundle.');
  }

  // Strictly validated via portalFetch -> assertAllowedPortalUrl (soliscloud.com HTTPS only)
  const bundleResp = await portalFetch(jsMatch[0], { method: 'GET' }, 12_000);
  const bundleTxt = await bundleResp.text();

  const prefixMatch = bundleTxt.match(/"(WEB \d+:)"\+/);
  const kyIdx = bundleTxt.search(/"WEB \d+:"\+/);
  const keyWindow = kyIdx > 0 ? bundleTxt.slice(Math.max(0, kyIdx - 6000), kyIdx + 120) : '';
  const keyArrMatches = [
    ...keyWindow.matchAll(/=\[("[A-Za-z0-9+/=]{16,}"(?:,"[A-Za-z0-9+/=]{16,}")+)\]/g),
  ];
  const verMatch = bundleTxt.match(/Version:"([0-9.]+)"/);

  if (!prefixMatch || keyArrMatches.length === 0) {
    throw new Error('Could not initialize SolisCloud web portal handshake.');
  }

  let webKey = '';
  for (let i = keyArrMatches.length - 1; i >= 0; i--) {
    try {
      const rawChunks = JSON.parse(`[${keyArrMatches[i][1]}]`) as string[];
      const decoded = rawChunks.map((chunk) => Buffer.from(chunk, 'base64').toString('utf8')).join('');
      if (/^[0-9a-fA-F]{24,64}$/.test(decoded)) {
        webKey = decoded;
        break;
      }
    } catch {
      // Try next candidate
    }
  }

  if (!webKey) {
    throw new Error('Invalid SolisCloud web portal handshake parameters.');
  }

  solisWebConfigCache = {
    prefix: prefixMatch[1],
    webKey,
    version: verMatch?.[1] || '5.3.121',
    fetchedAtMs: Date.now(),
  };
  return solisWebConfigCache;
}

interface SolisWebSession {
  config: SolisWebClientConfig;
  deviceId: string;
  cookieJar: string;
  csrfToken?: string;
}

function extractCookieValue(cookieJar: string, names: string[]): string | undefined {
  for (const part of cookieJar.split(';')) {
    const trimmed = part.trim();
    const eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    const k = trimmed.slice(0, eq).trim();
    const v = trimmed.slice(eq + 1).trim();
    if (v && names.some((n) => n.toLowerCase() === k.toLowerCase())) {
      return v;
    }
  }
  return undefined;
}

async function solisWebPost(
  session: SolisWebSession,
  apiPath: string,
  bodyObj: Record<string, unknown>
): Promise<{ ok: boolean; status: number; json: Record<string, unknown> | null; rawText: string }> {
  const cleanPayload: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(bodyObj)) {
    if (v !== undefined && v !== null && v !== '') cleanPayload[k] = v;
  }
  cleanPayload.localTime = Date.now();
  cleanPayload.localTimeZone = 5.5;
  cleanPayload.language = '2';

  const bodyStr = JSON.stringify(cleanPayload);
  const contentMd5 = crypto.createHash('md5').update(bodyStr).digest('base64');
  const gmtDate = new Date().toUTCString();
  const canonical = `POST\n${contentMd5}\napplication/json\n${gmtDate}\n${apiPath}`;
  const signature = crypto
    .createHmac('sha1', session.config.webKey)
    .update(canonical)
    .digest('base64');

  const headers: Record<string, string> = {
    'Content-Type': 'application/json;charset=UTF-8',
    'Content-MD5': contentMd5,
    Authorization: `${session.config.prefix}${signature}`,
    Time: gmtDate,
    'X-Cloud-Platform': 'GLY',
    language: '2',
    'Device-Id': session.deviceId,
    Version: session.config.version,
    platform: 'Web',
    Origin: 'https://www.soliscloud.com',
    Referer: 'https://www.soliscloud.com/overview/plantStation',
  };
  if (session.cookieJar) {
    headers.Cookie = session.cookieJar;
  }
  if (session.csrfToken) {
    headers.token = session.csrfToken;
  }

  const resp = await portalFetch(`https://www.soliscloud.com/api${apiPath}`, {
    method: 'POST',
    headers,
    body: bodyStr,
  });

  const headerToken =
    resp.headers.get('token') ||
    resp.headers.get('csrfToken') ||
    resp.headers.get('x-token') ||
    '';
  if (headerToken.trim() && !session.csrfToken) {
    session.csrfToken = headerToken.trim();
  }

  const setCookies = extractSetCookies(resp);
  if (setCookies) {
    session.cookieJar = mergeCookieHeader(session.cookieJar, setCookies);
    if (!session.csrfToken) {
      const cookieToken = extractCookieValue(session.cookieJar, ['token', 'csrfToken', 'X-Token']);
      if (cookieToken) {
        session.csrfToken = cookieToken;
      }
    }
  }

  const rawText = await resp.text();
  let json: Record<string, unknown> | null = null;
  try {
    json = JSON.parse(rawText) as Record<string, unknown>;
  } catch {
    json = null;
  }
  return { ok: resp.ok, status: resp.status, json, rawText };
}

async function solisSignedPost(
  apiBase: string,
  apiPath: string,
  bodyObj: Record<string, unknown>,
  keyId: string,
  keySecret: string
): Promise<{ ok: boolean; status: number; json: Record<string, unknown> | null }> {
  const reqBodyStr = JSON.stringify(bodyObj);
  const contentMd5 = crypto.createHash('md5').update(reqBodyStr).digest('base64');
  const gmtDate = new Date().toUTCString();
  const canonical = `POST\n${contentMd5}\napplication/json\n${gmtDate}\n${apiPath}`;
  const signature = crypto.createHmac('sha1', keySecret).update(canonical).digest('base64');

  const resp = await portalFetch(`${apiBase}${apiPath}`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json;charset=UTF-8',
      'Content-MD5': contentMd5,
      Date: gmtDate,
      Authorization: `API ${keyId}:${signature}`,
    },
    body: reqBodyStr,
  });
  const json = (await resp.json().catch(() => null)) as Record<string, unknown> | null;
  return { ok: resp.ok, status: resp.status, json };
}

function looksLikeSolisKeyId(val: string): boolean {
  return /^\d{15,24}$/.test(val.trim());
}

function extractSolisRecords(payload: unknown): Array<Record<string, unknown>> {
  if (!payload || typeof payload !== 'object') return [];
  if (Array.isArray(payload)) return payload as Array<Record<string, unknown>>;
  const root = payload as Record<string, unknown>;
  if (Array.isArray(root.records)) return root.records as Array<Record<string, unknown>>;
  if (Array.isArray(root.list)) return root.list as Array<Record<string, unknown>>;
  const page = root.page as Record<string, unknown> | undefined;
  if (page && Array.isArray(page.records)) return page.records as Array<Record<string, unknown>>;
  if (page && Array.isArray(page.list)) return page.list as Array<Record<string, unknown>>;
  const invPage = root.inverterPage as Record<string, unknown> | undefined;
  if (invPage && Array.isArray(invPage.records)) {
    return invPage.records as Array<Record<string, unknown>>;
  }
  const stationPage = root.stationPage as Record<string, unknown> | undefined;
  if (stationPage && Array.isArray(stationPage.records)) {
    return stationPage.records as Array<Record<string, unknown>>;
  }
  return [];
}

function buildSolisTelemetryResponse(opts: {
  inverterData: Record<string, unknown>;
  matchedInvSn?: string;
  matchedLogSn?: string;
  chosenStationId?: string;
  serialMatchVerified: boolean;
  loggerSignalPct?: number;
  loggerOnline?: boolean;
  historicalDailyLogs: NonNullable<CloudInverterSyncResponse['historicalDailyLogs']>;
  detectedFormat: string;
  discoveredPlants?: DiscoveredCloudPlant[];
}): CloudInverterSyncResponse {
  const {
    inverterData: d,
    matchedInvSn,
    matchedLogSn,
    chosenStationId,
    serialMatchVerified,
    loggerSignalPct,
    loggerOnline,
    historicalDailyLogs,
    detectedFormat,
  } = opts;

  const stamp = toIstStamp();
  const pacRaw = pickNum(d, ['pac', 'power', 'currentPower']) ?? 0;
  const pacUnit = pickStr(d, ['pacStr', 'powerStr']);
  const livePowerKw = toKwSmart(pacRaw, pacUnit || 'kw') ?? 0;
  const todayGenKwh = pickNum(d, ['eToday', 'dayEnergy', 'dayEnergy1']) ?? 0;
  const monthGenKwh = pickNum(d, ['eMonth', 'monthEnergy', 'monthEnergy1']);
  const yearGenKwh = pickNum(d, ['eYear', 'yearEnergy', 'yearEnergy1']);
  const lifetimeKwh = pickNum(d, ['eTotal', 'allEnergy', 'allEnergy1']);
  const todayUsageKwh = pickNum(d, ['homeLoadTodayEnergy', 'familyLoadPowerToday', 'homeLoadEnergy']);
  const todayExportKwh = pickNum(d, ['gridSellTodayEnergy', 'gridSellEnergy']);
  const todayImportKwh = pickNum(d, ['gridPurchasedTodayEnergy', 'gridPurchasedEnergy']);
  const hasSmartMeter =
    todayUsageKwh !== undefined || todayExportKwh !== undefined || todayImportKwh !== undefined;

  const pvStrings: InverterPvStringReading[] = [];
  for (let i = 1; i <= 4; i++) {
    const v = pickNum(d, [`uPv${i}`]);
    const a = pickNum(d, [`iPv${i}`]);
    const w =
      pickNum(d, [`pow${i}`]) ?? (v !== undefined && a !== undefined ? Math.round(v * a) : undefined);
    if ((v ?? 0) > 0 || (a ?? 0) > 0) {
      pvStrings.push({ id: `PV${i}`, voltageV: v, currentA: a, powerW: w });
    }
  }

  const stateNum = pickNum(d, ['state', 'inverterState']);
  const inverterStatus: InverterExtendedTelemetry['inverterStatus'] =
    stateNum === 1
      ? 'online'
      : stateNum === 2
        ? 'offline'
        : stateNum === 3
          ? 'fault'
          : stateNum === 4
            ? 'standby'
            : livePowerKw > 0
              ? 'online'
              : 'offline';

  const inverterStatusText =
    inverterStatus === 'online'
      ? 'Online'
      : inverterStatus === 'offline'
        ? loggerOnline === true
          ? 'Offline (No Sun / Standby) · Logger Online'
          : 'Offline / Standby'
        : inverterStatus === 'standby'
          ? 'Standby'
          : inverterStatus === 'fault'
            ? 'Alarm / Fault'
            : 'Synced';

  const extendedTelemetry = compactExtendedTelemetry({
    inverterStatus,
    inverterStatusText,
    inverterModel: pickStr(d, ['model', 'productModel', 'machine', 'inverterType']),
    firmwareVersion: pickStr(d, ['version', 'firmwareVersion', 'inverterSoftwareVersion']),
    loggerStatus:
      loggerOnline === true
        ? 'online'
        : loggerOnline === false
          ? 'offline'
          : inverterStatus === 'online'
            ? 'online'
            : 'unknown',
    loggerSignalPct,
    serialMatchVerified,
    matchedInverterSerial: matchedInvSn,
    matchedLoggerSerial: matchedLogSn,
    inverterTempC: pickNum(d, ['inverterTemperature', 'temperature']),
    gridVoltageV: pickNum(d, ['uAc1']),
    gridVoltageR: pickNum(d, ['uAc1']),
    gridVoltageS: pickNum(d, ['uAc2']),
    gridVoltageT: pickNum(d, ['uAc3']),
    acCurrentA: pickNum(d, ['iAc1']),
    gridFrequencyHz: pickNum(d, ['fac']),
    powerFactor: pickNum(d, ['powerFactor']),
    monthGenKwh,
    yearGenKwh,
    batterySocPct: pickNum(d, ['batteryCapacitySoc']),
    batteryPowerKw: toKwSmart(
      pickNum(d, ['batteryPower']),
      pickStr(d, ['batteryPowerStr']) || 'kw'
    ),
    batteryVoltageV: pickNum(d, ['batteryVoltage']),
    todayBatteryChargeKwh: pickNum(d, ['batteryTodayChargeEnergy']),
    todayBatteryDischargeKwh: pickNum(d, ['batteryTodayDischargeEnergy']),
    pvStrings,
    faultMessage: stateNum === 3 ? pickStr(d, ['alarmMsg', 'currentState']) : undefined,
    portalRegion: 'www.soliscloud.com',
  });

  const capacityRaw = pickNum(d, ['capacity', 'power', 'dcInputPower']);
  const capacityUnit = pickStr(d, ['capacityStr', 'powerStr']);
  const detectedCapacityKwp =
    capacityRaw !== undefined
      ? toKwSmart(capacityRaw, capacityUnit || (capacityRaw > 500 ? 'w' : 'kw'))
      : undefined;

  const statusTag =
    inverterStatus === 'offline' && loggerOnline === true
      ? 'Plant Offline (No Sun) · Logger Online'
      : inverterStatus === 'offline'
        ? 'Plant Offline / Standby'
        : 'Live';

  return {
    ok: true,
    brand: 'soliscloud',
    detectedBrand: 'soliscloud',
    providerName: 'SolisCloud',
    detectedFormat,
    detectedStationId: chosenStationId,
    detectedPlantName: pickStr(d, ['stationName', 'sno']) || 'SolisCloud Plant',
    detectedInverterSerial: matchedInvSn,
    detectedLoggerSerial: matchedLogSn,
    serialMatchVerified,
    detectedModelName: pickStr(d, ['model', 'productModel', 'machine']),
    detectedCapacityKwp,
    message: `Synced SolisCloud (${statusTag})${serialMatchVerified ? ' · Inverter & Logger verified' : ''}`,
    telemetry: {
      dateKey: stamp.dateKey,
      todayGenKwh: round2(Math.max(0, todayGenKwh)),
      livePowerKw: round2(Math.max(0, livePowerKw)),
      ...(todayUsageKwh !== undefined ? { todayUsageKwh: round2(Math.max(0, todayUsageKwh)) } : {}),
      ...(todayExportKwh !== undefined
        ? { todayExportKwh: round2(Math.max(0, todayExportKwh)) }
        : {}),
      ...(todayImportKwh !== undefined
        ? { todayImportKwh: round2(Math.max(0, todayImportKwh)) }
        : {}),
      ...(lifetimeKwh !== undefined
        ? { lifetimeKwh: Number(Math.max(0, lifetimeKwh).toFixed(1)) }
        : {}),
      hasSmartMeter,
      syncedAtIso: stamp.iso,
      syncedAtIst: stamp.ist,
      statusNote: `SolisCloud ${statusTag} · ${matchedInvSn || matchedLogSn || chosenStationId || 'Synced'}`,
    },
    extendedTelemetry,
    discoveredPlants:
      opts.discoveredPlants && opts.discoveredPlants.length > 0
        ? opts.discoveredPlants
        : undefined,
    historicalDailyLogs: historicalDailyLogs.length > 0 ? historicalDailyLogs.slice(-30) : undefined,
  };
}

async function syncSolisCloudWebLogin(params: PortalSyncParams): Promise<CloudInverterSyncResponse> {
  const config = await getSolisWebClientConfig();
  const session: SolisWebSession = {
    config,
    deviceId: crypto.randomBytes(32).toString('hex'),
    cookieJar: '',
  };

  const md5Pwd = crypto.createHash('md5').update(params.password.trim(), 'utf8').digest('hex');

  let loginRes = await solisWebPost(session, '/user/login2', {
    userInfo: params.username.trim(),
    passWord: md5Pwd,
    yingZhenType: 1,
  });

  // If SolisCloud rotated its web signing key, refresh once and retry
  if (loginRes.status === 401 || loginRes.status === 403 || !loginRes.json) {
    session.config = await getSolisWebClientConfig(true);
    loginRes = await solisWebPost(session, '/user/login2', {
      userInfo: params.username.trim(),
      passWord: md5Pwd,
      yingZhenType: 1,
    });
  }

  const loginCode = String(loginRes.json?.code ?? '');
  if (!loginRes.ok || loginCode !== '0') {
    const serverMsg = String(loginRes.json?.msg || '').trim();
    if (loginCode === '3' || loginCode === '4' || loginCode === '5') {
      return {
        ok: false,
        brand: 'soliscloud',
        providerName: 'SolisCloud',
        requiresApiCredentialsHint: true,
        error: `SolisCloud requested an account verification code (${serverMsg || '2-step verification'}). Sign in once on www.soliscloud.com to trust your account, or switch to API Integration and enter your KeyID & KeySecret.`,
      };
    }
    return {
      ok: false,
      brand: 'soliscloud',
      providerName: 'SolisCloud',
      error: serverMsg
        ? `SolisCloud login failed: ${serverMsg}`
        : `SolisCloud login failed (HTTP ${loginRes.status}). Verify your www.soliscloud.com username/email and password.`,
    };
  }

  const loginData = (loginRes.json?.data as Record<string, unknown>) || {};
  const csrfToken =
    pickStr(loginRes.json, ['csrfToken', 'token']) ||
    pickStr(loginData, ['csrfToken', 'token', 'accessToken']) ||
    extractCookieValue(session.cookieJar, ['token', 'csrfToken', 'X-Token']);
  if (csrfToken) {
    session.csrfToken = csrfToken;
  }

  // Step 2: Query ALL stations, inverters, and data loggers (stationType: '0' includes offline/nighttime plants!)
  const [stationRes, invListRes, collectorListRes] = await Promise.all([
    solisWebPost(session, '/station/list', {
      pageNo: 1,
      pageSize: 50,
      stationType: '0',
    }).catch(() => ({ ok: false, status: 0, json: null, rawText: '' })),
    solisWebPost(session, '/inverter/listV2', {
      pageNo: 1,
      pageSize: 50,
      stationType: '0',
      ...(params.stationId ? { stationId: params.stationId } : {}),
    }).catch(() => ({ ok: false, status: 0, json: null, rawText: '' })),
    solisWebPost(session, '/collector/listV2', {
      pageNo: 1,
      pageSize: 50,
      ...(params.stationId ? { stationId: params.stationId } : {}),
    }).catch(() => ({ ok: false, status: 0, json: null, rawText: '' })),
  ]);

  let stationRecords = extractSolisRecords(stationRes.json?.data);
  let invRecords = extractSolisRecords(invListRes.json?.data);
  let collectorRecords = extractSolisRecords(collectorListRes.json?.data);

  // If /station/list returned empty with stationType='0', retry without stationType filter
  if (stationRecords.length === 0) {
    const stFallback = await solisWebPost(session, '/station/list', {
      pageNo: 1,
      pageSize: 50,
    }).catch(() => ({ ok: false, status: 0, json: null, rawText: '' }));
    stationRecords = extractSolisRecords(stFallback.json?.data);
  }
  if (stationRecords.length === 0) {
    const stV2 = await solisWebPost(session, '/station/listV2', {
      pageNo: 1,
      pageSize: 50,
    }).catch(() => ({ ok: false, status: 0, json: null, rawText: '' }));
    stationRecords = extractSolisRecords(stV2.json?.data);
  }

  // If /inverter/listV2 returned empty, query per-station inverters
  if (invRecords.length === 0 && stationRecords.length > 0) {
    for (const st of stationRecords.slice(0, 20)) {
      const stId = pickStr(st, ['id', 'stationId']);
      if (!stId) continue;
      const stInvRes = await solisWebPost(session, '/inverter/listV2', {
        pageNo: 1,
        pageSize: 20,
        stationId: stId,
      }).catch(() => ({ ok: false, status: 0, json: null, rawText: '' }));
      const recs = extractSolisRecords(stInvRes.json?.data);
      if (recs.length > 0) {
        invRecords = invRecords.concat(recs);
      }
    }
  }

  // If all three endpoints returned an auth/API error code (not just empty list), surface exact server message
  if (invRecords.length === 0 && stationRecords.length === 0 && collectorRecords.length === 0) {
    const apiErr =
      pickStr(invListRes.json, ['msg', 'message']) ||
      pickStr(stationRes.json, ['msg', 'message']) ||
      pickStr(collectorListRes.json, ['msg', 'message']);
    const apiStatus = invListRes.status || stationRes.status || collectorListRes.status;
    return {
      ok: false,
      brand: 'soliscloud',
      providerName: 'SolisCloud',
      error: apiErr
        ? `Signed in to www.soliscloud.com, but SolisCloud returned: ${apiErr} (HTTP ${apiStatus}).`
        : 'Signed in to www.soliscloud.com successfully, but no inverter, plant, or data logger was returned for this account.',
    };
  }

  // Match by Inverter S/N or Logger (Collector) S/N across inverters, collectors, and stations
  const matchedInv = invRecords.find((rec) => {
    const sn = pickStr(rec, ['sn', 'inverterSn']);
    const col = pickStr(rec, ['collectorSn', 'collectorsn', 'dataloggerSn']);
    return (
      (params.inverterSerial && serialsMatch(params.inverterSerial, sn)) ||
      (params.loggerSerial && serialsMatch(params.loggerSerial, col))
    );
  });

  const matchedCol = collectorRecords.find((c) => {
    const colSn = pickStr(c, ['sn', 'collectorSn']);
    return params.loggerSerial ? serialsMatch(params.loggerSerial, colSn) : false;
  });

  const matchedStation =
    (matchedInv
      ? stationRecords.find(
          (st) => pickStr(st, ['id', 'stationId']) === pickStr(matchedInv, ['stationId'])
        )
      : undefined) ||
    (matchedCol
      ? stationRecords.find(
          (st) => pickStr(st, ['id', 'stationId']) === pickStr(matchedCol, ['stationId'])
        )
      : undefined) ||
    (params.stationId
      ? stationRecords.find((st) => pickStr(st, ['id', 'stationId']) === params.stationId)
      : undefined) ||
    stationRecords[0];

  const buildSolisDiscovered = (
    recs: Array<Record<string, unknown>>,
    stations: Array<Record<string, unknown>>
  ): DiscoveredCloudPlant[] => {
    const items: DiscoveredCloudPlant[] = [];
    const seen = new Set<string>();
    for (const rec of recs) {
      const stId = pickStr(rec, ['stationId', 'id']) || '';
      const sn = pickStr(rec, ['sn', 'inverterSn']);
      const key = `${stId}:${sn || ''}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const stObj = stations.find((s) => pickStr(s, ['id', 'stationId']) === stId);
      const pacRaw = pickNum(rec, ['pac', 'power']) ?? pickNum(stObj, ['power']);
      const pacKw = toKwSmart(pacRaw, pickStr(rec, ['pacStr', 'powerStr']) || 'kw');
      const eToday = pickNum(rec, ['eToday', 'etoday', 'dayEnergy']) ?? pickNum(stObj, ['dayEnergy']);
      const eTotal = pickNum(rec, ['eTotal', 'etotal', 'allEnergy']) ?? pickNum(stObj, ['allEnergy']);
      const capRaw = pickNum(rec, ['power', 'capacity']) ?? pickNum(stObj, ['capacity']);
      items.push({
        stationId: stId,
        plantName:
          pickStr(rec, ['stationName', 'sno']) ||
          pickStr(stObj, ['stationName', 'sno']) ||
          'SolisCloud Plant',
        capacityKwp: capRaw !== undefined ? toKwSmart(capRaw, pickStr(rec, ['powerStr', 'capacityStr']) || 'kw') : undefined,
        inverterSerial: sn,
        loggerSerial: pickStr(rec, ['collectorSn', 'collectorsn', 'dataloggerSn']),
        inverterModel: pickStr(rec, ['model', 'productModel', 'machine']),
        livePowerKw: pacKw,
        todayGenKwh: eToday !== undefined ? round2(Math.max(0, eToday)) : undefined,
        lifetimeKwh: eTotal !== undefined ? Number(Math.max(0, eTotal).toFixed(1)) : undefined,
        status:
          String(rec.state ?? stObj?.state) === '1'
            ? 'Online'
            : String(rec.state ?? stObj?.state) === '2'
              ? 'Offline'
              : 'Alarm',
      });
    }
    // Also include any stations not yet covered by inverter records
    for (const st of stations) {
      const stId = pickStr(st, ['id', 'stationId']) || '';
      if (!stId || items.some((i) => i.stationId === stId)) continue;
      const pacRaw = pickNum(st, ['power']);
      items.push({
        stationId: stId,
        plantName: pickStr(st, ['stationName', 'sno']) || 'SolisCloud Plant',
        capacityKwp: pickNum(st, ['capacity']),
        livePowerKw: toKwSmart(pacRaw, pickStr(st, ['powerStr']) || 'kw'),
        todayGenKwh: pickNum(st, ['dayEnergy', 'eToday']),
        lifetimeKwh: pickNum(st, ['allEnergy', 'eTotal']),
        status:
          String(st.state) === '1' ? 'Online' : String(st.state) === '2' ? 'Offline' : 'Alarm',
      });
    }
    return items;
  };

  const solisWebDiscovered = buildSolisDiscovered(invRecords, stationRecords);

  if (
    !matchedInv &&
    !matchedCol &&
    solisWebDiscovered.length > 1 &&
    !params.stationId &&
    !params.inverterSerial &&
    !params.loggerSerial
  ) {
    return {
      ok: false,
      brand: 'soliscloud',
      detectedBrand: 'soliscloud',
      providerName: 'SolisCloud',
      requiresPlantSelection: true,
      discoveredPlants: solisWebDiscovered,
      message: `Found ${solisWebDiscovered.length} SolisCloud plants/inverters on your account. Sync all or select a plant below.`,
    };
  }

  // Merge station summary + inverter summary so offline plants still carry plantName, capacity, and totals
  const chosenInv = matchedInv || invRecords[0];
  let inverterData: Record<string, unknown> = {
    ...(matchedStation || {}),
    ...(chosenInv || {}),
  };

  const invId = pickStr(chosenInv, ['id', 'inverterId']) || pickStr(matchedStation, ['inverterId']);
  let matchedInvSn =
    pickStr(chosenInv, ['sn', 'inverterSn']) ||
    pickStr(matchedStation, ['inverterSn']) ||
    params.inverterSerial;
  let matchedLogSn =
    pickStr(chosenInv, ['collectorSn', 'collectorsn', 'dataloggerSn']) ||
    pickStr(matchedCol, ['sn', 'collectorSn']) ||
    params.loggerSerial;
  let chosenStationId =
    pickStr(chosenInv, ['stationId']) ||
    pickStr(matchedCol, ['stationId']) ||
    pickStr(matchedStation, ['id', 'stationId']) ||
    params.stationId;

  // Step 3: Fetch full inverter telemetry via /inverter/detail (works even when inverter is offline/nighttime!)
  if (invId || matchedInvSn) {
    try {
      const detRes = await solisWebPost(session, '/inverter/detail', {
        ...(invId ? { id: invId } : {}),
        ...(matchedInvSn ? { sn: matchedInvSn } : {}),
      });
      if (
        detRes.ok &&
        String(detRes.json?.code) === '0' &&
        detRes.json?.data &&
        typeof detRes.json.data === 'object'
      ) {
        const detData = detRes.json.data as Record<string, unknown>;
        inverterData = { ...inverterData, ...detData };
        matchedInvSn = pickStr(detData, ['sn', 'inverterSn']) || matchedInvSn;
        matchedLogSn = pickStr(detData, ['collectorSn', 'collectorsn']) || matchedLogSn;
        chosenStationId = pickStr(detData, ['stationId']) || chosenStationId;
      }
    } catch {
      // Fallback to list summary fields
    }
  }

  // Also enrich from /station/detailMix if stationId is known (gives plant-level eToday, eMonth, eTotal, capacity even when inverter is offline!)
  if (chosenStationId) {
    try {
      const stDetRes = await solisWebPost(session, '/station/detailMix', {
        id: chosenStationId,
        needCheckSingleInverter: false,
      });
      if (
        stDetRes.ok &&
        String(stDetRes.json?.code) === '0' &&
        stDetRes.json?.data &&
        typeof stDetRes.json.data === 'object'
      ) {
        // Keep inverter-specific fields on top while filling missing station fields (stationName, capacity, dayEnergy, allEnergy)
        inverterData = { ...(stDetRes.json.data as Record<string, unknown>), ...inverterData };
      }
    } catch {
      // Optional station mix enrichment
    }
  }

  // Step 4: Verify Data Logger status & RSSI signal strength (works when logger is online while inverter is offline!)
  let loggerSignalPct: number | undefined;
  let loggerOnline: boolean | undefined;

  if (collectorRecords.length === 0 && chosenStationId) {
    try {
      const colRes = await solisWebPost(session, '/collector/listV2', {
        pageNo: 1,
        pageSize: 20,
        stationId: chosenStationId,
      });
      collectorRecords = extractSolisRecords(colRes.json?.data);
    } catch {
      // Optional collector diagnostics
    }
  }

  const colMatch =
    matchedCol ||
    collectorRecords.find((c) => serialsMatch(matchedLogSn || params.loggerSerial, pickStr(c, ['sn']))) ||
    collectorRecords[0];

  if (colMatch) {
    matchedLogSn = pickStr(colMatch, ['sn', 'collectorSn']) || matchedLogSn;
    const rssi = pickNum(colMatch, ['rssi', 'rssiLevel', 'signal']);
    if (rssi !== undefined) {
      loggerSignalPct =
        rssi < 0
          ? Math.max(0, Math.min(100, Math.round((rssi + 100) * 2)))
          : Math.min(100, Math.round(rssi));
    }
    const cState = pickNum(colMatch, ['state']);
    if (cState !== undefined) {
      loggerOnline = cState === 1;
    }
  }

  const serialMatchVerified =
    (!params.inverterSerial || serialsMatch(params.inverterSerial, matchedInvSn)) &&
    (!params.loggerSerial || serialsMatch(params.loggerSerial, matchedLogSn));

  // Step 5: Pull current month's daily generation logs via /chart/inverter/month
  const stamp = toIstStamp();
  const historicalDailyLogs: NonNullable<CloudInverterSyncResponse['historicalDailyLogs']> = [];
  if (invId || matchedInvSn) {
    try {
      const monthStr = stamp.dateKey.slice(0, 7);
      const mRes = await solisWebPost(session, '/chart/inverter/month', {
        ...(invId ? { id: invId } : {}),
        ...(matchedInvSn ? { sn: matchedInvSn } : {}),
        month: monthStr,
        money: 'INR',
      });
      const rawData = mRes.json?.data;
      const days = Array.isArray(rawData)
        ? (rawData as Array<Record<string, unknown>>)
        : rawData && typeof rawData === 'object' && Array.isArray((rawData as Record<string, unknown>).list)
          ? ((rawData as Record<string, unknown>).list as Array<Record<string, unknown>>)
          : [];
      for (const dayRow of days) {
        const dk = sanitizeDateKey(pickStr(dayRow, ['dateStr', 'date', 'time']));
        const gen = pickNum(dayRow, ['energy', 'eToday', 'value']);
        if (dk && gen !== undefined && gen >= 0) {
          historicalDailyLogs.push({
            dateKey: dk,
            generationKwh: round2(gen),
            consumptionKwh: pickNum(dayRow, ['consumeEnergy', 'homeLoadEnergy']),
            exportKwh: pickNum(dayRow, ['gridSellEnergy']),
            importKwh: pickNum(dayRow, ['gridPurchasedEnergy']),
          });
        }
      }
    } catch {
      // Optional history fetch
    }
  }

  return buildSolisTelemetryResponse({
    inverterData,
    matchedInvSn,
    matchedLogSn,
    chosenStationId,
    serialMatchVerified,
    loggerSignalPct,
    loggerOnline,
    historicalDailyLogs,
    detectedFormat: 'soliscloud_web_login',
    discoveredPlants: solisWebDiscovered,
  });
}

async function syncSolisCloudPortal(params: PortalSyncParams): Promise<CloudInverterSyncResponse> {
  const apiBase = (process.env.INVERTER_SOLIS_API_BASE || 'https://www.soliscloud.com:13333').replace(
    /\/+$/,
    ''
  );

  // Path A: Official API Integration mode (explicit authMode === 'api' OR numeric KeyID entered)
  const explicitApiMode = params.authMode === 'api';
  const candidateKeyId = (params.apiKey || params.username || '').trim();
  const candidateKeySecret = (params.apiSecret || params.password || '').trim();
  const userEnteredApiKey =
    (explicitApiMode && candidateKeyId.length > 0 && candidateKeySecret.length > 0) ||
    (looksLikeSolisKeyId(candidateKeyId) && candidateKeySecret.length >= 16);

  const keyId = userEnteredApiKey
    ? candidateKeyId
    : explicitApiMode
      ? process.env.INVERTER_SOLIS_KEY_ID || ''
      : '';
  const keySecret = userEnteredApiKey
    ? candidateKeySecret
    : explicitApiMode
      ? process.env.INVERTER_SOLIS_KEY_SECRET || ''
      : '';

  if (explicitApiMode && (!keyId || !keySecret)) {
    return {
      ok: false,
      brand: 'soliscloud',
      providerName: 'SolisCloud API',
      requiresApiCredentialsHint: true,
      error:
        'Enter your SolisCloud API KeyID and KeySecret to sync via API Integration (or switch to Manufacturer Website Login to sign in with your www.soliscloud.com email and password).',
    };
  }

  // Path B: Direct https://www.soliscloud.com/login email/username + password authentication
  if (!keyId || !keySecret) {
    return syncSolisCloudWebLogin(params);
  }

  let inverterData: Record<string, unknown> | null = null;
  let matchedInvSn = params.inverterSerial;
  let matchedLogSn = params.loggerSerial;
  let chosenStationId = params.stationId;
  let serialMatchVerified = false;
  let loggerSignalPct: number | undefined;
  let loggerOnline: boolean | undefined;

  // Step 1: If inverter S/N is provided, fetch /v1/api/inverterDetail directly
  if (params.inverterSerial) {
    const det = await solisSignedPost(
      apiBase,
      '/v1/api/inverterDetail',
      { sn: params.inverterSerial },
      keyId,
      keySecret
    );
    if (det.ok && det.json?.success && det.json.data && typeof det.json.data === 'object') {
      inverterData = det.json.data as Record<string, unknown>;
      matchedInvSn = pickStr(inverterData, ['sn']) || params.inverterSerial;
      matchedLogSn = pickStr(inverterData, ['collectorSn', 'collectorsn']) || params.loggerSerial;
      chosenStationId = pickStr(inverterData, ['stationId']) || chosenStationId;
      const invOk = serialsMatch(params.inverterSerial, matchedInvSn);
      const logOk = !params.loggerSerial || serialsMatch(params.loggerSerial, matchedLogSn);
      serialMatchVerified = invOk && logOk;
    }
  }

  let solisApiDiscovered: DiscoveredCloudPlant[] = [];
  // Step 2: If no inverterDetail yet (e.g. only Logger S/N or Station ID provided), scan inverterDetailList
  if (!inverterData) {
    const listRes = await solisSignedPost(
      apiBase,
      '/v1/api/inverterDetailList',
      { pageNo: 1, pageSize: 50, ...(params.stationId ? { stationId: params.stationId } : {}) },
      keyId,
      keySecret
    );
    const records = extractSolisRecords(listRes.json?.data);

    if (!listRes.ok || listRes.json?.success === false) {
      return {
        ok: false,
        brand: 'soliscloud',
        providerName: 'SolisCloud',
        error: `SolisCloud API authentication failed: ${String(listRes.json?.msg || `HTTP ${listRes.status}`)}. Verify your KeyID and KeySecret.`,
      };
    }

    if (records.length === 0) {
      return {
        ok: false,
        brand: 'soliscloud',
        providerName: 'SolisCloud',
        error: 'Signed in to SolisCloud, but no inverters were found on this account.',
      };
    }

    solisApiDiscovered = records.map((rec) => {
      const pacKw = toKwSmart(pickNum(rec, ['pac']), pickStr(rec, ['pacStr']) || 'kw');
      const eToday = pickNum(rec, ['eToday', 'etoday']);
      const eTotal = pickNum(rec, ['eTotal', 'etotal']);
      return {
        stationId: pickStr(rec, ['stationId']) || '',
        plantName: pickStr(rec, ['stationName']) || 'SolisCloud Plant',
        capacityKwp: pickNum(rec, ['power']),
        inverterSerial: pickStr(rec, ['sn']),
        loggerSerial: pickStr(rec, ['collectorSn']),
        inverterModel: pickStr(rec, ['model', 'productModel', 'machine']),
        livePowerKw: pacKw,
        todayGenKwh: eToday !== undefined ? round2(Math.max(0, eToday)) : undefined,
        lifetimeKwh: eTotal !== undefined ? Number(Math.max(0, eTotal).toFixed(1)) : undefined,
        status:
          String(rec.state) === '1'
            ? 'Online'
            : String(rec.state) === '2'
              ? 'Offline'
              : 'Alarm',
      };
    });

    const matchedRec = records.find((rec) => {
      const sn = pickStr(rec, ['sn']);
      const col = pickStr(rec, ['collectorSn']);
      return (
        (params.inverterSerial && serialsMatch(params.inverterSerial, sn)) ||
        (params.loggerSerial && serialsMatch(params.loggerSerial, col))
      );
    });

    if (
      !matchedRec &&
      solisApiDiscovered.length > 1 &&
      !params.stationId &&
      !params.inverterSerial &&
      !params.loggerSerial
    ) {
      return {
        ok: false,
        brand: 'soliscloud',
        detectedBrand: 'soliscloud',
        providerName: 'SolisCloud',
        requiresPlantSelection: true,
        discoveredPlants: solisApiDiscovered,
        message: `Found ${solisApiDiscovered.length} SolisCloud plants/inverters on your account. Sync all or select a plant below.`,
      };
    }

    inverterData = matchedRec || records[0];
    matchedInvSn = pickStr(inverterData, ['sn']);
    matchedLogSn = pickStr(inverterData, ['collectorSn']);
    chosenStationId = pickStr(inverterData, ['stationId']) || chosenStationId;
    serialMatchVerified =
      (!params.inverterSerial || serialsMatch(params.inverterSerial, matchedInvSn)) &&
      (!params.loggerSerial || serialsMatch(params.loggerSerial, matchedLogSn));
  }

  // Step 3: Query collectorList to verify Data Logger status & RSSI signal strength
  if (matchedLogSn || chosenStationId) {
    try {
      const colRes = await solisSignedPost(
        apiBase,
        '/v1/api/collectorList',
        { pageNo: 1, pageSize: 20, ...(chosenStationId ? { stationId: chosenStationId } : {}) },
        keyId,
        keySecret
      );
      const colRecords = extractSolisRecords(colRes.json?.data);
      const colMatch =
        colRecords.find((c) => serialsMatch(matchedLogSn || params.loggerSerial, pickStr(c, ['sn']))) ||
        colRecords[0];
      if (colMatch) {
        matchedLogSn = pickStr(colMatch, ['sn']) || matchedLogSn;
        const rssi = pickNum(colMatch, ['rssi', 'rssiLevel']);
        if (rssi !== undefined) {
          loggerSignalPct =
            rssi < 0
              ? Math.max(0, Math.min(100, Math.round((rssi + 100) * 2)))
              : Math.min(100, Math.round(rssi));
        }
        const cState = pickNum(colMatch, ['state']);
        loggerOnline = cState === 1;
      }
    } catch {
      // Optional logger diagnostics
    }
  }

  // Step 4: Pull current month daily logs via /v1/api/inverterMonth
  const stamp = toIstStamp();
  const historicalDailyLogs: NonNullable<CloudInverterSyncResponse['historicalDailyLogs']> = [];
  if (matchedInvSn) {
    try {
      const monthStr = stamp.dateKey.slice(0, 7);
      const mRes = await solisSignedPost(
        apiBase,
        '/v1/api/inverterMonth',
        { sn: matchedInvSn, month: monthStr, money: 'INR' },
        keyId,
        keySecret
      );
      const days = Array.isArray(mRes.json?.data)
        ? (mRes.json.data as Array<Record<string, unknown>>)
        : [];
      for (const dayRow of days) {
        const dk = sanitizeDateKey(pickStr(dayRow, ['dateStr', 'date']));
        const gen = pickNum(dayRow, ['energy', 'eToday']);
        if (dk && gen !== undefined && gen >= 0) {
          historicalDailyLogs.push({
            dateKey: dk,
            generationKwh: round2(gen),
            consumptionKwh: pickNum(dayRow, ['consumeEnergy']),
            exportKwh: pickNum(dayRow, ['gridSellEnergy']),
            importKwh: pickNum(dayRow, ['gridPurchasedEnergy']),
          });
        }
      }
    } catch {
      // Optional history fetch
    }
  }

  return buildSolisTelemetryResponse({
    inverterData,
    matchedInvSn,
    matchedLogSn,
    chosenStationId,
    serialMatchVerified,
    loggerSignalPct,
    loggerOnline,
    historicalDailyLogs,
    detectedFormat: 'soliscloud_api',
    discoveredPlants: solisApiDiscovered,
  });
}

// ============================================================================
// 2. POLYCAB SOLAR MONITORING
//    Web UI: https://pv.polycabmonitoring.com/dist/#/login/index
//    Monitoring API: https://pv.polycabmonitoring.com/dist/server/api/CodeIgniter/index.php/Senergytec/web/v2
//    Operation/OSS (Installer) API: https://pro.polycabmonitoring.com/API/CodeIgniter/index.php
// ============================================================================
const POLYCAB_PV_ROOT =
  'https://pv.polycabmonitoring.com/dist/server/api/CodeIgniter/index.php';
const POLYCAB_PRO_ROOT =
  'https://pro.polycabmonitoring.com/API/CodeIgniter/index.php';
const POLYCAB_API_BASE = `${POLYCAB_PV_ROOT}/Senergytec/web/v2`;
const POLYCAB_SIGN_KEY = '05469137076236813460585715952089';
const POLYCAB_SIGN_IV = '5161557162012237';
const POLYCAB_PWD_KEY = '5587391672468425';
const POLYCAB_PWD_IV = '7915378420485316';

function polycabSignPayload(payload: Record<string, unknown>): string {
  const keys = Object.keys(payload)
    .filter(
      (k) =>
        payload[k] !== '' &&
        payload[k] !== undefined &&
        typeof payload[k] !== 'boolean' &&
        payload[k] !== null
    )
    .sort();
  let raw = '';
  for (const k of keys) {
    raw += Array.isArray(payload[k]) ? `${k}=Array&` : `${k}=${payload[k]}&`;
  }
  raw = `${raw.replace(/^&+|&+$/g, '')}&${POLYCAB_SIGN_KEY}`;
  const cipher = crypto.createCipheriv(
    'aes-256-cbc',
    Buffer.from(POLYCAB_SIGN_KEY, 'utf8'),
    Buffer.from(POLYCAB_SIGN_IV, 'utf8')
  );
  return cipher.update(raw, 'utf8', 'base64') + cipher.final('base64');
}

function polycabDecryptMemberPwd(encrypted: string): string | null {
  try {
    const decipher = crypto.createDecipheriv(
      'aes-128-cbc',
      Buffer.from(POLYCAB_PWD_KEY, 'utf8'),
      Buffer.from(POLYCAB_PWD_IV, 'utf8')
    );
    const b64Str = decipher.update(encrypted, 'base64', 'utf8') + decipher.final('utf8');
    const jsonText = Buffer.from(b64Str, 'base64').toString('utf8');
    const parsed = JSON.parse(jsonText) as Record<string, unknown>;
    return typeof parsed?.password === 'string' ? parsed.password : null;
  } catch {
    return null;
  }
}

async function polycabPostUrl(
  fullUrl: string,
  payload: Record<string, unknown>,
  token = '',
  originHost: 'pv' | 'pro' = 'pv',
  timeoutMs = 8_000
): Promise<unknown> {
  const signedBody = { sign: polycabSignPayload(payload), ...payload };
  const origin =
    originHost === 'pro' ? 'https://pro.polycabmonitoring.com' : 'https://pv.polycabmonitoring.com';
  const referer =
    originHost === 'pro'
      ? 'https://pro.polycabmonitoring.com/'
      : 'https://pv.polycabmonitoring.com/dist/';
  const resp = await portalFetch(
    fullUrl,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        Authorization: token,
        Origin: origin,
        Referer: referer,
      },
      body: JSON.stringify(signedBody),
    },
    timeoutMs
  );
  if (!resp.ok) return null;
  return resp.json().catch(() => null);
}

async function polycabPost(
  path: string,
  payload: Record<string, unknown>,
  token = '',
  apiBase = POLYCAB_API_BASE,
  originHost: 'pv' | 'pro' = 'pv',
  timeoutMs = 8_000
): Promise<Record<string, unknown> | null> {
  const json = await polycabPostUrl(`${apiBase}${path}`, payload, token, originHost, timeoutMs);
  return json && typeof json === 'object' && !Array.isArray(json)
    ? (json as Record<string, unknown>)
    : null;
}

interface PolycabGroupEntry {
  group: Record<string, unknown>;
  memberAutoId: string;
  token: string;
  apiBase: string;
  originHost: 'pv' | 'pro';
  ownerLabel?: string;
}

async function syncPolycabPortal(params: PortalSyncParams): Promise<CloudInverterSyncResponse> {
  const username = params.username.trim();
  const password = params.password.replace(/\\/, '');
  const deadlineMs = Date.now() + 18_000;
  const hasTimeBudget = () => Date.now() < deadlineMs;

  const parseStatusFromGroup = (g: Record<string, unknown>): string => {
    const st = (g.InverterStatus as Record<string, unknown>) || {};
    if ((numVal(st.Green) ?? 0) > 0) return 'Online';
    if ((numVal(st.red) ?? 0) > 0) return 'Fault';
    if ((numVal(st.yellow) ?? 0) > 0) return 'Standby';
    if ((numVal(st.gray) ?? 0) > 0) return 'Offline';
    return (numVal(g.CurrPac) ?? 0) > 0 ? 'Online' : 'Offline';
  };

  let authModeLabel: 'monitoring' | 'operation_oss' = 'monitoring';
  let primaryToken = '';
  let primaryMemberAutoId = '';
  let activeApiBase = POLYCAB_API_BASE;
  let activeOrigin: 'pv' | 'pro' = 'pv';
  let lastErrorMsg = '';
  const allGroupEntries: PolycabGroupEntry[] = [];
  const seenGroupIds = new Set<string>();

  const ingestGroups = (
    rawGroups: Array<Record<string, unknown>>,
    memberAutoId: string,
    token: string,
    apiBase: string,
    originHost: 'pv' | 'pro',
    ownerLabel?: string
  ) => {
    const visible = rawGroups.filter((g) => g && g.view !== false);
    const list = visible.length > 0 ? visible : rawGroups;
    for (const g of list) {
      if (!g || typeof g !== 'object') continue;
      const gid = pickStr(g, ['AutoID', 'GroupAutoID', 'AutoId', 'id']) || '';
      if (!gid || seenGroupIds.has(gid)) continue;
      seenGroupIds.add(gid);
      allGroupEntries.push({ group: g, memberAutoId, token, apiBase, originHost, ownerLabel });
      if (allGroupEntries.length >= 50) break;
    }
  };

  // Run Tab 1 (Monitoring) & Tab 2 (Operation/Installer OSS) logins in parallel for fast response (~0.7s)
  const [monV1Res, monV0Res, ossProRes, ossPvRes] = await Promise.all([
    polycabPost('/Inverterapi/UserLogin_v1', {
      MemberID: username,
      Password: password,
      type: '1',
    }).catch(() => null),
    polycabPost('/Inverterapi/UserLogin', {
      MemberID: username,
      Password: password,
      remember: false,
      type: '1',
    }).catch(() => null),
    polycabPostUrl(
      `${POLYCAB_PRO_ROOT}/v2/operationAes256/login`,
      { MemberID: username, PassWord: password },
      '',
      'pro'
    ).catch(() => null),
    polycabPostUrl(
      `${POLYCAB_PV_ROOT}/v2/operationAes256/login`,
      { MemberID: username, PassWord: password },
      '',
      'pv'
    ).catch(() => null),
  ]);

  const loginJson =
    monV1Res && String(monV1Res.status || '').toLowerCase() === 'ok'
      ? monV1Res
      : monV0Res && String(monV0Res.status || '').toLowerCase() === 'ok'
        ? monV0Res
        : null;

  if (!loginJson) {
    lastErrorMsg =
      pickStr(monV1Res, ['message', 'msg', 'error']) ||
      pickStr(monV0Res, ['message', 'msg', 'error']) ||
      '';
  }

  if (loginJson) {
    primaryToken = pickStr(loginJson, ['token']) || '';
    primaryMemberAutoId = pickStr(loginJson, ['MemberAutoID', 'memberAutoId', 'AutoID', 'id']) || '';
    if (primaryToken && primaryMemberAutoId) {
      const [groupListJson, subMembersJson] = await Promise.all([
        polycabPost(
          '/Inverterapi/GroupList',
          { MemberAutoID: primaryMemberAutoId, inputValue: '' },
          primaryToken
        ).catch(() => null),
        polycabPost(
          '/Inverterapi/getAllAllMember',
          { MemberAutoID: primaryMemberAutoId },
          primaryToken
        ).catch(() => null),
      ]);

      const rawGroups = Array.isArray(groupListJson?.AllGroupList)
        ? (groupListJson.AllGroupList as Array<Record<string, unknown>>)
        : [];
      ingestGroups(rawGroups, primaryMemberAutoId, primaryToken, POLYCAB_API_BASE, 'pv');

      // Inspect sub-members in parallel batches of 6 (with deadline guard)
      const subRows = Array.isArray(subMembersJson?.data)
        ? (subMembersJson.data as Array<Record<string, unknown>>)
        : [];
      const uniqueSubs = subRows
        .filter((s) => {
          const sid = pickStr(s, ['AutoID', 'MemberAutoID', 'id']);
          return Boolean(sid && sid !== primaryMemberAutoId);
        })
        .slice(0, 18);

      for (let i = 0; i < uniqueSubs.length && allGroupEntries.length < 50 && hasTimeBudget(); i += 6) {
        const batch = uniqueSubs.slice(i, i + 6);
        const batchResults = await Promise.all(
          batch.map(async (sub) => {
            const subId = pickStr(sub, ['AutoID', 'MemberAutoID', 'id']) || '';
            const sg = await polycabPost(
              '/Inverterapi/GroupList',
              { MemberAutoID: subId, inputValue: '' },
              primaryToken,
              POLYCAB_API_BASE,
              'pv',
              6_000
            ).catch(() => null);
            return { subId, owner: pickStr(sub, ['MemberID']), sg };
          })
        );
        for (const r of batchResults) {
          const subGroups = Array.isArray(r.sg?.AllGroupList)
            ? (r.sg.AllGroupList as Array<Record<string, unknown>>)
            : [];
          ingestGroups(subGroups, r.subId, primaryToken, POLYCAB_API_BASE, 'pv', r.owner);
        }
      }
    }
  } else {
    // Tab 2: Operation / Installer (OSS) Login -> pro.polycabmonitoring.com
    const ossProObj =
      ossProRes && typeof ossProRes === 'object' && !Array.isArray(ossProRes)
        ? (ossProRes as Record<string, unknown>)
        : null;
    const ossPvObj =
      ossPvRes && typeof ossPvRes === 'object' && !Array.isArray(ossPvRes)
        ? (ossPvRes as Record<string, unknown>)
        : null;

    let ossToken = '';
    let ossRoot = POLYCAB_PRO_ROOT;
    let ossOrigin: 'pro' | 'pv' = 'pro';

    if (ossProObj && String(ossProObj.status || '').toLowerCase() === 'success' && pickStr(ossProObj, ['token'])) {
      ossToken = pickStr(ossProObj, ['token']) || '';
      ossRoot = POLYCAB_PRO_ROOT;
      ossOrigin = 'pro';
    } else if (ossPvObj && String(ossPvObj.status || '').toLowerCase() === 'success' && pickStr(ossPvObj, ['token'])) {
      ossToken = pickStr(ossPvObj, ['token']) || '';
      ossRoot = POLYCAB_PV_ROOT;
      ossOrigin = 'pv';
    }

    if (!ossToken) {
      return {
        ok: false,
        brand: 'polycab',
        providerName: 'Polycab Solar Monitoring',
        error:
          lastErrorMsg ||
          'Polycab Solar Monitoring login failed on both Monitoring (pv.polycabmonitoring.com) and Operation/Installer (pro.polycabmonitoring.com). Verify your MemberID/username and password.',
      };
    }

    authModeLabel = 'operation_oss';
    primaryToken = ossToken;
    activeApiBase = `${ossRoot}/Senergytec/web/v2`;
    activeOrigin = ossOrigin;

    // Fetch pages 1 & 2 of terminal customer monitor users in parallel
    const nowStamp = toIstStamp();
    const nowTime = new Date().toTimeString().slice(0, 8);
    const pageResponses = await Promise.all(
      [1, 2].map((page) =>
        polycabPostUrl(
          `${ossRoot}/v2/operationAes256/terminaluserinfo`,
          {
            MemberID: username,
            OperationName: '',
            Page: page,
            Search: '',
            inDate: nowStamp.dateKey,
            inTime: nowTime,
            status: 0,
            GoodsID: '',
            InstallDate: '',
          },
          ossToken,
          ossOrigin,
          7_000
        ).catch(() => null)
      )
    );

    const terminalUsers: Array<Record<string, unknown>> = [];
    const seenMemberIds = new Set<string>();
    for (const pageData of pageResponses) {
      const rows = Array.isArray(pageData)
        ? (pageData as Array<Record<string, unknown>>)
        : pageData &&
            typeof pageData === 'object' &&
            Array.isArray((pageData as Record<string, unknown>).data)
          ? ((pageData as Record<string, unknown>).data as Array<Record<string, unknown>>)
          : [];
      for (const r of rows) {
        const mid = pickStr(r, ['MemberID', 'memberId', 'MemberAutoID', 'AutoID']);
        if (mid && !seenMemberIds.has(mid)) {
          seenMemberIds.add(mid);
          terminalUsers.push(r);
        }
      }
    }

    // Resolve each customer's plants in parallel batches of 6 (with 18s total budget!)
    const senergyBase = `${ossRoot}/Senergytec/web/v2`;
    const cappedUsers = terminalUsers.slice(0, 18);
    for (let i = 0; i < cappedUsers.length && allGroupEntries.length < 50 && hasTimeBudget(); i += 6) {
      const batch = cappedUsers.slice(i, i + 6);
      const batchOut = await Promise.all(
        batch.map(async (userRow) => {
          const custMemberId = pickStr(userRow, ['MemberID', 'memberId']);
          let custAutoId = pickStr(userRow, ['MemberAutoID', 'AutoID', 'memberAutoId']) || '';
          let custToken = ossToken;

          if (!custAutoId && custMemberId) {
            try {
              const encRaw = await polycabPostUrl(
                `${senergyBase}/Inverterapi/getEncryptPWD`,
                { MemberID: custMemberId },
                ossToken,
                ossOrigin,
                5_500
              );
              const encStr =
                typeof encRaw === 'string'
                  ? encRaw
                  : encRaw && typeof encRaw === 'object'
                    ? pickStr(encRaw as Record<string, unknown>, ['data', 'password', 'pwd']) || ''
                    : '';
              const decryptedPwd = encStr ? polycabDecryptMemberPwd(encStr) : null;
              if (decryptedPwd !== null) {
                const custLogin = await polycabPost(
                  '/Inverterapi/UserLogin',
                  {
                    MemberID: custMemberId,
                    Password: decryptedPwd,
                    remember: false,
                    type: '1',
                  },
                  ossToken,
                  senergyBase,
                  ossOrigin,
                  5_500
                );
                if (custLogin) {
                  custAutoId = pickStr(custLogin, ['MemberAutoID', 'AutoID']) || '';
                  custToken = pickStr(custLogin, ['token']) || ossToken;
                }
              }
            } catch {
              return null;
            }
          }

          if (!custAutoId) return null;
          const gRes = await polycabPost(
            '/Inverterapi/GroupList',
            { MemberAutoID: custAutoId, inputValue: '' },
            custToken,
            senergyBase,
            ossOrigin,
            6_000
          ).catch(() => null);
          const rawGroups = Array.isArray(gRes?.AllGroupList)
            ? (gRes.AllGroupList as Array<Record<string, unknown>>)
            : [];
          return { custAutoId, custToken, custMemberId, rawGroups };
        })
      );

      for (const item of batchOut) {
        if (!item) continue;
        if (!primaryMemberAutoId) primaryMemberAutoId = item.custAutoId;
        ingestGroups(
          item.rawGroups,
          item.custAutoId,
          item.custToken,
          senergyBase,
          ossOrigin,
          item.custMemberId
        );
      }
    }
  }

  if (!primaryToken) {
    return {
      ok: false,
      brand: 'polycab',
      providerName: 'Polycab Solar Monitoring',
      error: 'Signed in to Polycab Solar Monitoring, but session token was missing.',
    };
  }

  // Build full list of ALL connected Polycab plants directly from GroupList (instant, no wasted N+1 calls!)
  const discovered: DiscoveredCloudPlant[] = [];
  let chosenEntry: PolycabGroupEntry | null = null;
  let chosenGroupInverters: Array<Record<string, unknown>> = [];
  let matchedInvSn = params.inverterSerial;
  let matchedLogSn = params.loggerSerial;
  let serialMatchVerified = false;

  const needsSerialScan = Boolean(params.inverterSerial || params.loggerSerial);

  // Only inspect GroupDetailList across plants when serial matching was explicitly requested
  const devicesByGroupId = new Map<string, Array<Record<string, unknown>>>();
  if (needsSerialScan && allGroupEntries.length > 0 && hasTimeBudget()) {
    const scanTargets = allGroupEntries.slice(0, 12);
    for (let i = 0; i < scanTargets.length && hasTimeBudget(); i += 6) {
      const batch = scanTargets.slice(i, i + 6);
      const resList = await Promise.all(
        batch.map(async (entry) => {
          const gid = pickStr(entry.group, ['AutoID', 'GroupAutoID', 'AutoId', 'id']) || '';
          if (!gid) return null;
          const devListJson = await polycabPost(
            '/Inverterapi/GroupDetailList',
            { MemberAutoID: entry.memberAutoId, GroupAutoID: gid },
            entry.token,
            entry.apiBase,
            entry.originHost,
            5_500
          ).catch(() => null);
          const invList = Array.isArray(devListJson?.AllInverterList)
            ? (devListJson.AllInverterList as Array<Record<string, unknown>>)
            : [];
          return { gid, invList };
        })
      );
      for (const r of resList) {
        if (r) devicesByGroupId.set(r.gid, r.invList);
      }
    }
  }

  for (const entry of allGroupEntries) {
    const g = entry.group;
    const gid = pickStr(g, ['AutoID', 'GroupAutoID', 'AutoId', 'id']) || '';
    if (!gid) continue;
    const pacW = pickNum(g, ['CurrPac', 'pac']) ?? 0;
    const eTodayWh = pickNum(g, ['EToday', 'eToday']);
    const eTotalWh = pickNum(g, ['ETotal', 'eTotal']);
    const kwp = pickNum(g, ['GoodsKWP', 'kwp', 'capacity']);
    const rawPlantName =
      pickStr(g, ['GoodsTypeName', 'GroupName', 'name']) || `Polycab Plant ${gid}`;
    const plantName =
      entry.ownerLabel && !rawPlantName.toLowerCase().includes(entry.ownerLabel.toLowerCase())
        ? `${rawPlantName} (${entry.ownerLabel})`
        : rawPlantName;
    const address = pickStr(g, ['Address', 'address']);
    const status = parseStatusFromGroup(g);

    const invList = devicesByGroupId.get(gid) || [];
    const gInvSn = invList.length > 0 ? pickStr(invList[0], ['GoodsID', 'InverterSN', 'sn']) : undefined;
    const gModel = invList.length > 0 ? pickStr(invList[0], ['ModelName', 'GoodsName', 'model']) : undefined;

    if (invList.length > 0 && needsSerialScan) {
      const matchedDev = invList.find((inv) => {
        const sn = pickStr(inv, ['GoodsID', 'InverterSN', 'sn']);
        const log = pickStr(inv, ['DataLogger', 'LoggerSN', 'WifiSN']);
        return (
          (params.inverterSerial && serialsMatch(params.inverterSerial, sn)) ||
          (params.loggerSerial &&
            (serialsMatch(params.loggerSerial, log) || serialsMatch(params.loggerSerial, sn)))
        );
      });
      if (matchedDev) {
        chosenEntry = entry;
        chosenGroupInverters = invList;
        matchedInvSn = pickStr(matchedDev, ['GoodsID', 'InverterSN', 'sn']) || matchedInvSn;
        matchedLogSn = pickStr(matchedDev, ['DataLogger', 'LoggerSN', 'WifiSN']) || matchedLogSn;
        serialMatchVerified = true;
      }
    }

    if (params.stationId && params.stationId === gid) {
      chosenEntry = entry;
      if (invList.length > 0) chosenGroupInverters = invList;
      matchedInvSn = gInvSn || matchedInvSn;
    }

    discovered.push({
      stationId: gid,
      plantName,
      capacityKwp: kwp !== undefined ? round2(kwp) : undefined,
      inverterSerial: gInvSn,
      inverterModel: gModel,
      livePowerKw: round2(Math.max(0, pacW / 1000)),
      todayGenKwh: eTodayWh !== undefined ? round2(Math.max(0, eTodayWh / 1000)) : undefined,
      lifetimeKwh: eTotalWh !== undefined ? Number(Math.max(0, eTotalWh / 1000).toFixed(1)) : undefined,
      address,
      status,
    });
  }

  // Fallback: if no plant groups exist, query standalone member inverters via getAllMemberInverter
  if (discovered.length === 0 && primaryMemberAutoId) {
    const allInvJson = await polycabPost(
      '/Inverterapi/getAllMemberInverter',
      { AutoId: '', MemberAutoID: primaryMemberAutoId },
      primaryToken,
      activeApiBase,
      activeOrigin
    );
    const invs = Array.isArray(allInvJson?.inverterlist)
      ? (allInvJson.inverterlist as Array<Record<string, unknown>>)
      : [];
    if (invs.length === 0) {
      return {
        ok: false,
        brand: 'polycab',
        providerName: 'Polycab Solar Monitoring',
        error: 'Signed in to Polycab Solar Monitoring, but no plants or inverters were found under this account.',
      };
    }
    for (const inv of invs.slice(0, 50)) {
      const id = pickStr(inv, ['AutoId', 'AutoID', 'GoodsID']) || '';
      const sn = pickStr(inv, ['GoodsID', 'InverterSN']);
      discovered.push({
        stationId: id,
        plantName: pickStr(inv, ['GoodsName', 'GoodsID']) || `Polycab Inverter ${sn || id}`,
        inverterSerial: sn,
        livePowerKw: toKwSmart(pickNum(inv, ['CurrPac']), 'w'),
        todayGenKwh:
          pickNum(inv, ['EToday']) !== undefined ? round2((pickNum(inv, ['EToday']) ?? 0) / 1000) : undefined,
        lifetimeKwh:
          pickNum(inv, ['ETotal']) !== undefined ? Number(((pickNum(inv, ['ETotal']) ?? 0) / 1000).toFixed(1)) : undefined,
      });
    }
  }

  if (discovered.length === 0) {
    return {
      ok: false,
      brand: 'polycab',
      providerName: 'Polycab Solar Monitoring',
      error: 'Signed in to Polycab Solar Monitoring, but no plants or inverters were found under this account.',
    };
  }

  if (
    !params.stationId &&
    !serialMatchVerified &&
    discovered.length > 1 &&
    !params.inverterSerial &&
    !params.loggerSerial
  ) {
    return {
      ok: false,
      brand: 'polycab',
      detectedBrand: 'polycab',
      providerName: 'Polycab Solar Monitoring',
      requiresPlantSelection: true,
      discoveredPlants: discovered,
      message: `Found ${discovered.length} Polycab Solar plants on your account. Sync all or select a plant below.`,
    };
  }

  if (!chosenEntry && allGroupEntries.length > 0) {
    chosenEntry =
      (params.stationId
        ? allGroupEntries.find(
            (e) => pickStr(e.group, ['AutoID', 'GroupAutoID', 'AutoId', 'id']) === params.stationId
          )
        : undefined) || allGroupEntries[0];
  }

  const chosenGroup = chosenEntry?.group || null;
  const chosenId =
    pickStr(chosenGroup, ['AutoID', 'GroupAutoID', 'AutoId', 'id']) ||
    discovered[0]?.stationId ||
    '';
  const detailMemberId = chosenEntry?.memberAutoId || primaryMemberAutoId;
  const detailToken = chosenEntry?.token || primaryToken;
  const detailApiBase = chosenEntry?.apiBase || activeApiBase;
  const detailOrigin = chosenEntry?.originHost || activeOrigin;

  // Fetch detailed GroupDetailInfo (NOTE: exact key is GroupAutoId with lowercase d!) & GroupDetailList
  let detailInfo: Record<string, unknown> = {};
  if (chosenId && detailMemberId) {
    const [infoRes, listRes] = await Promise.all([
      polycabPost(
        '/Inverterapi/GroupDetailInfo',
        { MemberAutoID: detailMemberId, GroupAutoId: chosenId },
        detailToken,
        detailApiBase,
        detailOrigin
      ).catch(() => null),
      chosenGroupInverters.length === 0
        ? polycabPost(
            '/Inverterapi/GroupDetailList',
            { MemberAutoID: detailMemberId, GroupAutoID: chosenId },
            detailToken,
            detailApiBase,
            detailOrigin
          ).catch(() => null)
        : Promise.resolve(null),
    ]);
    if (infoRes) detailInfo = infoRes;
    if (listRes && Array.isArray(listRes.AllInverterList)) {
      chosenGroupInverters = listRes.AllInverterList as Array<Record<string, unknown>>;
    }
  }

  const primaryInv = chosenGroupInverters[0] || {};
  const stamp = toIstStamp();

  const pacW =
    pickNum(detailInfo, ['CurrPac', 'pac']) ??
    pickNum(chosenGroup, ['CurrPac', 'pac']) ??
    pickNum(primaryInv, ['CurrPac']) ??
    0;
  const eTodayWh =
    pickNum(detailInfo, ['EToday', 'eToday']) ??
    pickNum(chosenGroup, ['EToday', 'eToday']) ??
    pickNum(primaryInv, ['EToday']) ??
    0;
  const eTotalWh =
    pickNum(detailInfo, ['ETotal', 'eTotal']) ??
    pickNum(chosenGroup, ['ETotal', 'eTotal']) ??
    pickNum(primaryInv, ['ETotal']);
  const eMonthWh = pickNum(detailInfo, ['EMonth', 'eMonth']);
  const capacityKwp =
    pickNum(detailInfo, ['GoodsKWP', 'kwp']) ??
    pickNum(chosenGroup, ['GoodsKWP', 'kwp']) ??
    discovered.find((d) => d.stationId === chosenId)?.capacityKwp;

  const finalInvSn =
    matchedInvSn || pickStr(primaryInv, ['GoodsID', 'InverterSN', 'sn']) || undefined;
  const finalModel = pickStr(primaryInv, ['ModelName', 'GoodsName', 'model']);
  const plantName =
    discovered.find((d) => d.stationId === chosenId)?.plantName ||
    pickStr(chosenGroup, ['GoodsTypeName', 'GroupName', 'name']) ||
    'Polycab Solar Plant';
  const statusText = chosenGroup ? parseStatusFromGroup(chosenGroup) : pacW > 0 ? 'Online' : 'Offline';

  const extendedTelemetry = compactExtendedTelemetry({
    inverterStatus:
      statusText === 'Online'
        ? 'online'
        : statusText === 'Fault'
          ? 'fault'
          : statusText === 'Standby'
            ? 'standby'
            : 'offline',
    inverterStatusText: statusText,
    inverterModel: finalModel,
    matchedInverterSerial: finalInvSn,
    matchedLoggerSerial: matchedLogSn,
    serialMatchVerified,
    monthGenKwh: eMonthWh !== undefined ? round2(Math.max(0, eMonthWh / 1000)) : undefined,
    portalRegion:
      authModeLabel === 'operation_oss' ? 'pro.polycabmonitoring.com' : 'pv.polycabmonitoring.com',
  });

  return {
    ok: true,
    brand: 'polycab',
    detectedBrand: 'polycab',
    providerName: 'Polycab Solar Monitoring',
    detectedFormat:
      authModeLabel === 'operation_oss'
        ? 'polycab_senergytec_oss_cloud'
        : 'polycab_senergytec_cloud',
    detectedStationId: chosenId,
    detectedPlantName: plantName,
    detectedInverterSerial: finalInvSn,
    detectedLoggerSerial: matchedLogSn,
    detectedModelName: finalModel,
    serialMatchVerified,
    detectedCapacityKwp: capacityKwp !== undefined ? round2(capacityKwp) : undefined,
    message: `Synced live Polycab Solar telemetry for ${plantName}${discovered.length > 1 ? ` (${discovered.length} plants connected)` : ''}`,
    telemetry: {
      dateKey: stamp.dateKey,
      todayGenKwh: round2(Math.max(0, eTodayWh / 1000)),
      livePowerKw: round2(Math.max(0, pacW / 1000)),
      ...(eTotalWh !== undefined
        ? { lifetimeKwh: Number(Math.max(0, eTotalWh / 1000).toFixed(1)) }
        : {}),
      hasSmartMeter: false,
      syncedAtIso: stamp.iso,
      syncedAtIst: stamp.ist,
      statusNote: `Polycab Solar Monitoring · ${finalInvSn || chosenId || 'Synced'}`,
    },
    extendedTelemetry,
    discoveredPlants: discovered.length > 0 ? discovered : undefined,
  };
}

// ============================================================================
// SMART AUTO-DETECT ORDERING BY SERIAL NUMBER PREFIXES & CREDENTIALS
// ============================================================================
function inferPortalTryOrder(params: PortalSyncParams): CloudPortalBrand[] {
  const inv = normSerial(params.inverterSerial);
  const log = normSerial(params.loggerSerial);
  const user = params.username.trim();

  if (looksLikeSolisKeyId(user)) {
    return ['soliscloud', 'polycab'];
  }
  if (/^(PSIS|PSHS|PC|SEN)/.test(inv)) {
    return ['polycab', 'soliscloud'];
  }
  if (
    /^(100|110|120|140|150|160|170|180|181)/.test(inv) ||
    /^(S2|S3|300|400|5A1)/.test(log)
  ) {
    return ['soliscloud', 'polycab'];
  }
  return ['soliscloud', 'polycab'];
}

async function runSinglePortalAdapter(
  brand: CloudPortalBrand,
  params: PortalSyncParams
): Promise<CloudInverterSyncResponse> {
  switch (brand) {
    case 'soliscloud':
      return syncSolisCloudPortal(params);
    case 'polycab':
      return syncPolycabPortal(params);
  }
}

export async function runCloudPortalAdapter(
  brand: string,
  params: PortalSyncParams
): Promise<CloudInverterSyncResponse> {
  const normalized = String(brand || 'soliscloud').trim().toLowerCase() as CloudPortalBrand;
  if (!CLOUD_PORTAL_BRANDS.includes(normalized)) {
    return {
      ok: false,
      brand: 'soliscloud',
      error: `Brand "${brand}" does not use manufacturer cloud portal login.`,
    };
  }
  return runSinglePortalAdapter(normalized, params);
}

// ============================================================================
// EXPRESS ROUTE HANDLERS
// ============================================================================
export async function handleInverterPortalSync(req: express.Request, res: express.Response) {
  const body = req.body || {};
  const rawBrand = String(body.brand || 'auto').trim().toLowerCase();
  const authMode: 'website' | 'api' = body.authMode === 'api' ? 'api' : 'website';
  const autoDetect = rawBrand === 'auto' || Boolean(body.autoDetect);
  const username = typeof body.username === 'string' ? body.username.trim().slice(0, 140) : '';
  const password = typeof body.password === 'string' ? body.password.slice(0, 200) : '';
  const apiKey = typeof body.apiKey === 'string' ? body.apiKey.trim().slice(0, 140) : '';
  const apiSecret = typeof body.apiSecret === 'string' ? body.apiSecret.trim().slice(0, 200) : '';
  const inverterSerial =
    typeof body.inverterSerial === 'string' ? body.inverterSerial.trim().slice(0, 80) : '';
  const loggerSerial =
    typeof body.loggerSerial === 'string' ? body.loggerSerial.trim().slice(0, 80) : '';
  const stationId = typeof body.stationId === 'string' ? body.stationId.trim().slice(0, 80) : '';
  const region = typeof body.region === 'string' ? body.region.trim().slice(0, 40) : undefined;

  const hasWebsiteCreds = Boolean(username && password);
  const hasApiCreds = Boolean(apiKey && apiSecret);

  if (authMode === 'website' && !hasWebsiteCreds) {
    res.status(200).json({
      ok: false,
      brand: (CLOUD_PORTAL_BRANDS.includes(rawBrand as CloudPortalBrand)
        ? rawBrand
        : 'soliscloud') as InverterBrandId,
      error: 'Enter your manufacturer website email/username and password to log in and sync.',
    });
    return;
  }

  if (authMode === 'api' && !hasApiCreds && !hasWebsiteCreds) {
    res.status(200).json({
      ok: false,
      brand: (CLOUD_PORTAL_BRANDS.includes(rawBrand as CloudPortalBrand)
        ? rawBrand
        : 'soliscloud') as InverterBrandId,
      error: 'Enter your Manufacturer API Key / KeyID and API Secret / KeySecret to sync via API.',
    });
    return;
  }

  const syncParams: PortalSyncParams = {
    authMode,
    username: username || apiKey,
    password: password || apiSecret,
    apiKey: apiKey || undefined,
    apiSecret: apiSecret || undefined,
    inverterSerial: inverterSerial || undefined,
    loggerSerial: loggerSerial || undefined,
    stationId: stationId || undefined,
    region,
  };

  try {
    if (!autoDetect && CLOUD_PORTAL_BRANDS.includes(rawBrand as CloudPortalBrand)) {
      const result = await runSinglePortalAdapter(rawBrand as CloudPortalBrand, syncParams);
      // Always return HTTP 200 with structured JSON ({ ok: false, error }) so Cloud Run / proxies
      // never intercept 502 responses and replace our JSON payload with an HTML error page.
      res.status(200).json(result);
      return;
    }

    // Automatic Multi-Portal Detection: try inferred brand order until one authenticates
    const order = inferPortalTryOrder(syncParams);
    const errors: string[] = [];

    for (const candidateBrand of order) {
      try {
        const result = await runSinglePortalAdapter(candidateBrand, syncParams);
        if (result.ok || result.requiresPlantSelection) {
          res.status(200).json(result);
          return;
        }
        if (result.error) {
          errors.push(`${result.providerName || candidateBrand}: ${result.error}`);
        }
      } catch (err) {
        errors.push(
          `${candidateBrand}: ${err instanceof Error ? err.message : 'Portal unreachable'}`
        );
      }
    }

    res.status(200).json({
      ok: false,
      brand: order[0],
      error:
        errors[0] ||
        'Could not authenticate against SolisCloud or Polycab Solar Monitoring with these credentials. Select your exact inverter brand and re-verify your portal login.',
    });
  } catch (err) {
    res.status(200).json({
      ok: false,
      brand: (CLOUD_PORTAL_BRANDS.includes(rawBrand as CloudPortalBrand)
        ? rawBrand
        : 'soliscloud') as InverterBrandId,
      error:
        err instanceof Error
          ? `Cloud portal sync failed: ${err.message}`
          : 'Cloud portal sync timed out. Please retry.',
    });
  }
}

export async function handleInverterPortalPing(req: express.Request, res: express.Response) {
  const body = req.body || {};
  const rawBrand = String(body.brand || 'soliscloud').trim().toLowerCase();

  const probeUrlByBrand: Record<string, string> = {
    soliscloud: 'https://www.soliscloud.com',
    polycab: 'https://pv.polycabmonitoring.com',
  };

  const targetUrl = probeUrlByBrand[rawBrand] || probeUrlByBrand.soliscloud;
  const startedAt = Date.now();
  try {
    const resp = await portalFetch(targetUrl, { method: 'HEAD' }, 5000);
    const latencyMs = Math.max(1, Date.now() - startedAt);
    res.json({
      reachable: true,
      latencyMs,
      httpStatus: resp.status,
      host: new URL(targetUrl).hostname,
    });
  } catch (err) {
    res.json({
      reachable: false,
      latencyMs: null,
      error: err instanceof Error ? err.message : 'Cloud portal did not respond.',
    });
  }
}
