import path from 'path';
import type { Express, NextFunction, Request, Response } from 'express';

export interface ThreatScanResult {
  safe: boolean;
  reason?: string;
}

export type SupportedImageMime = 'image/jpeg' | 'image/png' | 'image/webp';

const MAX_ZIP_DECOMPRESSED_RATIO_BYTES = 16 * 1024 * 1024; // 16 MB hard cap

// Standard EICAR antivirus test signature (split to avoid static false positives on source files)
const EICAR_FRAGMENT_A = 'X5O!P%@AP[4\\PZX54(P^)7CC)7}$';
const EICAR_FRAGMENT_B = 'EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*';
const EICAR_SIGNATURE = `${EICAR_FRAGMENT_A}${EICAR_FRAGMENT_B}`;

// Executable binary headers that must never appear in uploaded media or spreadsheets
const EXECUTABLE_PREFIXES: Array<{ label: string; bytes: number[] }> = [
  { label: 'Windows PE/EXE/DLL executable', bytes: [0x4d, 0x5a] }, // MZ
  { label: 'Linux ELF executable', bytes: [0x7f, 0x45, 0x4c, 0x46] }, // \x7fELF
  { label: 'macOS Mach-O binary', bytes: [0xfe, 0xed, 0xfa, 0xce] },
  { label: 'macOS Mach-O 64-bit binary', bytes: [0xfe, 0xed, 0xfa, 0xcf] },
  { label: 'macOS Mach-O LE binary', bytes: [0xce, 0xfa, 0xed, 0xfe] },
  { label: 'macOS Mach-O 64-bit LE binary', bytes: [0xcf, 0xfa, 0xed, 0xfe] },
  { label: 'Java class / Universal binary', bytes: [0xca, 0xfe, 0xba, 0xbe] },
  { label: 'Shell script (#!)', bytes: [0x23, 0x21] }, // #!
  { label: 'Windows MSI/OLE compound binary', bytes: [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1] },
];

// Dangerous text/script signatures blocked inside uploaded images (polyglot / XSS defense)
const IMAGE_POLYGLOT_PATTERNS: RegExp[] = [
  /<script[\s>]/i,
  /<\/script>/i,
  /<svg[\s>]/i,
  /<iframe[\s>]/i,
  /<!doctype\s+html/i,
  /<html[\s>]/i,
  /<\?php/i,
  /javascript\s*:/i,
  /\bonerror\s*=/i,
  /\bonload\s*=/i,
];

// Dangerous ZIP/Office entries inside .xlsx files (VBA macros, ActiveX, embedded OLE executables, XXE)
const XLSX_FORBIDDEN_MARKERS: Array<{ label: string; marker: string }> = [
  { label: 'VBA macro project (vbaProject.bin)', marker: 'vbaproject.bin' },
  { label: 'Excel 4.0 macro sheet (xl/macrosheets)', marker: 'xl/macrosheets' },
  { label: 'Embedded ActiveX control', marker: 'xl/activex/' },
  { label: 'Embedded OLE object/executable', marker: 'xl/embeddings/' },
  { label: 'External XML entity declaration (XXE)', marker: '<!entity' },
  { label: 'XML DOCTYPE injection', marker: '<!doctype' },
];

function startsWithBytes(buf: Buffer, sig: number[]): boolean {
  if (buf.length < sig.length) return false;
  for (let i = 0; i < sig.length; i++) {
    if (buf[i] !== sig[i]) return false;
  }
  return true;
}

/**
 * Verifies the actual binary magic bytes of an uploaded image buffer
 * (never trusts client-supplied MIME headers or file extensions alone).
 */
export function detectVerifiedImageType(
  buffer: Buffer
): { mimeType: SupportedImageMime; ext: 'jpg' | 'png' | 'webp' } | null {
  if (!buffer || buffer.length < 12) return null;

  // JPEG: FF D8 FF
  if (buffer[0] === 0xff && buffer[1] === 0xd8 && buffer[2] === 0xff) {
    return { mimeType: 'image/jpeg', ext: 'jpg' };
  }

  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (startsWithBytes(buffer, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return { mimeType: 'image/png', ext: 'png' };
  }

  // WebP: RIFF....WEBP
  if (
    buffer[0] === 0x52 &&
    buffer[1] === 0x49 &&
    buffer[2] === 0x46 &&
    buffer[3] === 0x46 &&
    buffer[8] === 0x57 &&
    buffer[9] === 0x45 &&
    buffer[10] === 0x42 &&
    buffer[11] === 0x50
  ) {
    return { mimeType: 'image/webp', ext: 'webp' };
  }

  return null;
}

/**
 * Scans an uploaded image buffer for disguised executables, EICAR malware signatures,
 * and embedded HTML/SVG/JS polyglot payloads.
 */
export function scanImageBufferForThreats(buffer: Buffer, maxBytes: number): ThreatScanResult {
  if (!buffer || buffer.length === 0) {
    return { safe: false, reason: 'Empty file rejected.' };
  }
  if (buffer.length > maxBytes) {
    return { safe: false, reason: `File exceeds maximum allowed size (${Math.round(maxBytes / (1024 * 1024))} MB).` };
  }

  for (const exe of EXECUTABLE_PREFIXES) {
    if (startsWithBytes(buffer, exe.bytes)) {
      return { safe: false, reason: `Blocked executable payload (${exe.label}).` };
    }
  }

  const detected = detectVerifiedImageType(buffer);
  if (!detected) {
    return { safe: false, reason: 'File binary signature does not match a valid JPEG, PNG, or WebP image.' };
  }

  // Check EICAR test signature anywhere in payload
  if (buffer.includes(EICAR_SIGNATURE, 0, 'latin1')) {
    return { safe: false, reason: 'Malware test signature detected and blocked.' };
  }

  // Scan leading/trailing text segments for HTML/SVG/JS/PHP polyglot payloads
  const headText = buffer.subarray(0, Math.min(buffer.length, 65536)).toString('latin1');
  const tailText =
    buffer.length > 65536
      ? buffer.subarray(Math.max(0, buffer.length - 65536)).toString('latin1')
      : '';
  const combined = `${headText}\n${tailText}`;

  for (const pat of IMAGE_POLYGLOT_PATTERNS) {
    if (pat.test(combined)) {
      return { safe: false, reason: 'Blocked embedded script or HTML/SVG polyglot content inside image.' };
    }
  }

  return { safe: true };
}

/**
 * Scans an uploaded or disk-reloaded .xlsx workbook buffer to block:
 * - Non-OOXML / executable files
 * - EICAR signatures
 * - VBA macros (vbaProject.bin), Excel 4.0 macrosheets, ActiveX controls, embedded OLE binaries
 * - XML External Entity (XXE) / DOCTYPE payloads
 * - Oversized / zip-bomb archives
 */
export function scanXlsxBufferForThreats(buffer: Buffer, maxBytes = 6 * 1024 * 1024): ThreatScanResult {
  if (!buffer || buffer.length < 30) {
    return { safe: false, reason: 'Invalid or empty spreadsheet file.' };
  }
  if (buffer.length > maxBytes) {
    return { safe: false, reason: 'Spreadsheet exceeds maximum allowed size (6 MB).' };
  }

  // Must start with standard ZIP local file header PK\x03\x04
  if (buffer[0] !== 0x50 || buffer[1] !== 0x4b || buffer[2] !== 0x03 || buffer[3] !== 0x04) {
    return { safe: false, reason: 'Invalid .xlsx archive signature. Only standard macro-free .xlsx files are accepted.' };
  }

  if (buffer.includes(EICAR_SIGNATURE, 0, 'latin1')) {
    return { safe: false, reason: 'Malware signature detected and blocked.' };
  }

  const lowerLatin1 = buffer.toString('latin1').toLowerCase();
  for (const forbidden of XLSX_FORBIDDEN_MARKERS) {
    if (lowerLatin1.includes(forbidden.marker)) {
      return {
        safe: false,
        reason: `Blocked unsafe spreadsheet containing ${forbidden.label}. Save as a clean macro-free .xlsx file.`,
      };
    }
  }

  // Lightweight ZIP Central Directory inspection for zip-bomb / path-traversal entries
  // Central Directory file header signature: PK\x01\x02 (0x50 0x4b 0x01 0x02)
  let totalUncompressed = 0;
  let entryCount = 0;
  let offset = 0;
  while (offset < buffer.length - 46) {
    const idx = buffer.indexOf(Buffer.from([0x50, 0x4b, 0x01, 0x02]), offset);
    if (idx === -1 || idx + 46 > buffer.length) break;
    entryCount += 1;
    if (entryCount > 400) {
      return { safe: false, reason: 'Spreadsheet archive contains too many entries.' };
    }
    const uncompressedSize = buffer.readUInt32LE(idx + 24);
    const nameLen = buffer.readUInt16LE(idx + 28);
    const extraLen = buffer.readUInt16LE(idx + 30);
    const commentLen = buffer.readUInt16LE(idx + 32);
    totalUncompressed += uncompressedSize;
    if (totalUncompressed > MAX_ZIP_DECOMPRESSED_RATIO_BYTES) {
      return { safe: false, reason: 'Spreadsheet archive exceeds safe uncompressed size limit (zip-bomb defense).' };
    }
    if (idx + 46 + nameLen <= buffer.length) {
      const entryName = buffer
        .subarray(idx + 46, idx + 46 + nameLen)
        .toString('utf8')
        .toLowerCase();
      if (entryName.includes('..') || entryName.startsWith('/') || entryName.startsWith('\\')) {
        return { safe: false, reason: 'Blocked spreadsheet archive containing invalid entry path.' };
      }
      if (
        entryName.endsWith('.exe') ||
        entryName.endsWith('.dll') ||
        entryName.endsWith('.bat') ||
        entryName.endsWith('.ps1') ||
        entryName.endsWith('.vbs') ||
        entryName.endsWith('.js') ||
        entryName.endsWith('.bin')
      ) {
        return { safe: false, reason: `Blocked spreadsheet containing executable/binary attachment (${entryName}).` };
      }
    }
    offset = idx + 46 + nameLen + extraLen + commentLen;
  }

  return { safe: true };
}

/**
 * Resolves a filename strictly inside baseDir using path.resolve + trailing path.sep boundary check.
 */
export function resolveConfinedChildPath(baseDir: string, fileName: string): string | null {
  const cleanName = String(fileName || '').trim();
  if (!cleanName || !/^[a-zA-Z0-9._-]+$/.test(cleanName) || cleanName.includes('..')) {
    return null;
  }
  const resolvedBase = path.resolve(baseDir);
  const resolvedTarget = path.resolve(resolvedBase, cleanName);
  const prefix = resolvedBase.endsWith(path.sep) ? resolvedBase : `${resolvedBase}${path.sep}`;
  if (!resolvedTarget.startsWith(prefix)) {
    return null;
  }
  return resolvedTarget;
}

/**
 * Extracts client IP safely (respecting Cloudflare CF-Connecting-IP and X-Forwarded-For).
 */
export function getSafeClientIp(req: Request): string {
  const cfIp = req.headers['cf-connecting-ip'];
  if (typeof cfIp === 'string' && cfIp.trim()) {
    return cfIp.trim().slice(0, 64);
  }
  const forwarded = req.headers['x-forwarded-for'];
  if (typeof forwarded === 'string' && forwarded.trim()) {
    return forwarded.split(',')[0].trim().slice(0, 64);
  }
  return (req.socket?.remoteAddress || 'unknown').slice(0, 64);
}

/**
 * In-memory sliding-window rate limiter for API routes (brute-force & DDoS flood protection).
 */
export function createMemoryRateLimiter(options: {
  maxRequests: number;
  windowMs: number;
  message?: string;
}) {
  const buckets = new Map<string, { count: number; resetAtMs: number }>();

  return (req: Request, res: Response, next: NextFunction): void => {
    if (req.method === 'OPTIONS') {
      next();
      return;
    }
    const now = Date.now();
    // Periodic opportunistic cleanup so map stays bounded
    if (buckets.size > 5000) {
      for (const [k, v] of buckets.entries()) {
        if (now > v.resetAtMs) buckets.delete(k);
      }
    }
    const ip = getSafeClientIp(req);
    const bucket = buckets.get(ip);
    if (!bucket || now > bucket.resetAtMs) {
      buckets.set(ip, { count: 1, resetAtMs: now + options.windowMs });
      next();
      return;
    }
    if (bucket.count >= options.maxRequests) {
      const retrySec = Math.max(1, Math.ceil((bucket.resetAtMs - now) / 1000));
      res.setHeader('Retry-After', String(retrySec));
      res.status(429).json({
        ok: false,
        error: options.message || 'Too many requests. Please wait a moment and try again.',
      });
      return;
    }
    bucket.count += 1;
    next();
  };
}

/**
 * Applies hardened HTTP security headers across Express routes without breaking iframe previews.
 */
export function applySecurityMiddleware(app: Express): void {
  // Never advertise Express version/fingerprint
  app.disable('x-powered-by');

  app.use((req: Request, res: Response, next: NextFunction) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader(
      'Permissions-Policy',
      'camera=(self), geolocation=(self), microphone=(), payment=(), usb=(), bluetooth=()'
    );
    res.setHeader('X-Permitted-Cross-Domain-Policies', 'none');

    const proto = String(req.headers['x-forwarded-proto'] || req.protocol || '').toLowerCase();
    if (proto === 'https') {
      res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    }

    if (req.path.startsWith('/api/')) {
      res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate, private');
      res.setHeader('Pragma', 'no-cache');
      res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
      res.setHeader('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'");
    }

    next();
  });

  // Global API flood guard (300 requests / 5 minutes per IP)
  app.use(
    '/api',
    createMemoryRateLimiter({
      maxRequests: 300,
      windowMs: 5 * 60 * 1000,
      message: 'Rate limit exceeded. Please wait briefly before retrying.',
    })
  );
}
