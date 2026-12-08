import type { Express, Request, Response } from 'express';
import fs from 'fs';
import path from 'path';

interface FirebasePublicConfig {
  projectId: string;
  appId: string;
  apiKey: string;
  authDomain: string;
  firestoreDatabaseId: string;
  storageBucket: string;
  messagingSenderId: string;
}

interface PendingAuthSession {
  createdAt: number;
  idToken: string;
  refreshToken: string;
  uid: string;
  email: string;
  displayName: string;
  emailVerified: boolean;
}

const DEFAULT_FIREBASE_CONFIG: FirebasePublicConfig = {
  projectId: 'gen-lang-client-0081644580',
  appId: '1:492771890616:web:d020f97f20d8d4a7016b4d',
  apiKey: 'AIzaSyAg7B5tI45TX9y-86a5aJ_CTCSbzVRGXJ4',
  authDomain: 'gen-lang-client-0081644580.firebaseapp.com',
  firestoreDatabaseId: 'ai-studio-solarplant-474531b1-5b82-4e28-ba32-abbcb4263731',
  storageBucket: 'gen-lang-client-0081644580.firebasestorage.app',
  messagingSenderId: '492771890616',
};

const SESSION_ID_RE = /^[A-Za-z0-9_-]{12,80}$/;
const SESSION_TTL_MS = 3 * 60 * 1000;
const MAX_SESSIONS = 200;

const completedSessions = new Map<string, PendingAuthSession>();

function loadFirebaseConfig(): FirebasePublicConfig {
  try {
    const cfgPath = path.resolve(process.cwd(), 'firebase-applet-config.json');
    if (fs.existsSync(cfgPath)) {
      const parsed = JSON.parse(fs.readFileSync(cfgPath, 'utf8')) as Partial<FirebasePublicConfig>;
      if (parsed.projectId && parsed.apiKey && parsed.firestoreDatabaseId) {
        return {
          ...DEFAULT_FIREBASE_CONFIG,
          ...parsed,
        };
      }
    }
  } catch {
    // Fallback to built-in Solar Planner Pro Firebase project config
  }
  return DEFAULT_FIREBASE_CONFIG;
}

function pruneExpiredSessions(): void {
  const now = Date.now();
  for (const [key, item] of completedSessions.entries()) {
    if (now - item.createdAt > SESSION_TTL_MS) {
      completedSessions.delete(key);
    }
  }
  while (completedSessions.size > MAX_SESSIONS) {
    const firstKey = completedSessions.keys().next().value;
    if (!firstKey) break;
    completedSessions.delete(firstKey);
  }
}

export function validateLoopbackCallback(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > 160) return '';
  try {
    const u = new URL(trimmed);
    if (u.protocol !== 'http:') return '';
    if (u.hostname !== '127.0.0.1' && u.hostname !== 'localhost') return '';
    const port = Number(u.port || '80');
    if (!Number.isInteger(port) || port < 1024 || port > 65535) return '';
    if (u.pathname !== '/firebase-callback') return '';
    return `${u.protocol}//${u.hostname}:${port}${u.pathname}`;
  } catch {
    return '';
  }
}

function safeJsonForHtmlScript(value: unknown): string {
  return JSON.stringify(value).replace(/</g, '\\u003c').replace(/>/g, '\\u003e').replace(/&/g, '\\u0026');
}

function renderFirebaseBridgeHtml(params: {
  config: FirebasePublicConfig;
  sessionId: string;
  callbackUrl: string;
}): string {
  const bootPayload = safeJsonForHtmlScript({
    firebaseConfig: {
      apiKey: params.config.apiKey,
      authDomain: params.config.authDomain,
      projectId: params.config.projectId,
      storageBucket: params.config.storageBucket,
      messagingSenderId: params.config.messagingSenderId,
      appId: params.config.appId,
    },
    firestoreDatabaseId: params.config.firestoreDatabaseId,
    sessionId: params.sessionId,
    callbackUrl: params.callbackUrl,
  });

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>SOLAR PLANNER PRO — Firebase Cloud Sign-In</title>
  <style>
    :root { color-scheme: light dark; }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      min-height: 100vh;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: linear-gradient(145deg, #0b1220 0%, #162238 55%, #0f172a 100%);
      color: #f8fafc;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 20px;
    }
    .card {
      width: 100%;
      max-width: 440px;
      background: rgba(15, 23, 42, 0.92);
      border: 1px solid rgba(148, 163, 184, 0.25);
      border-radius: 22px;
      padding: 28px;
      box-shadow: 0 24px 60px rgba(0, 0, 0, 0.45);
    }
    .badge {
      display: inline-block;
      font-size: 11px;
      font-weight: 700;
      letter-spacing: 0.08em;
      text-transform: uppercase;
      color: #fbbf24;
      background: rgba(251, 191, 36, 0.14);
      border: 1px solid rgba(251, 191, 36, 0.35);
      border-radius: 999px;
      padding: 4px 10px;
      margin-bottom: 12px;
    }
    h1 { margin: 0 0 8px; font-size: 22px; line-height: 1.25; }
    p { margin: 0 0 16px; color: #cbd5e1; font-size: 14px; line-height: 1.5; }
    .btn {
      width: 100%;
      border: 0;
      border-radius: 14px;
      padding: 14px 18px;
      font-size: 15px;
      font-weight: 700;
      cursor: pointer;
      display: flex;
      align-items: center;
      justify-content: center;
      gap: 10px;
      background: #f97316;
      color: #ffffff;
      transition: opacity 0.15s ease;
    }
    .btn:disabled { opacity: 0.6; cursor: wait; }
    .status {
      margin-top: 16px;
      padding: 12px 14px;
      border-radius: 12px;
      font-size: 13px;
      line-height: 1.45;
      background: rgba(30, 41, 59, 0.85);
      border: 1px solid rgba(148, 163, 184, 0.2);
      color: #e2e8f0;
      word-break: break-word;
    }
    .status.ok {
      background: rgba(22, 163, 74, 0.16);
      border-color: rgba(34, 197, 94, 0.45);
      color: #bbf7d0;
    }
    .status.err {
      background: rgba(220, 38, 38, 0.16);
      border-color: rgba(248, 113, 113, 0.45);
      color: #fecaca;
    }
    .meta {
      margin-top: 14px;
      font-size: 11.5px;
      color: #94a3b8;
    }
  </style>
</head>
<body>
  <div class="card">
    <div class="badge">SOLAR PLANNER PRO · FIREBASE CLOUD</div>
    <h1>Connect Google Cloud Account</h1>
    <p>Sign in with your verified Google account to enable direct real-time Firestore sync (Attendance, Leaves, Tour Bills, Leads, Quotations, Maintenance &amp; USC History) in SOLAR PLANNER PRO.</p>
    <button id="googleBtn" class="btn" type="button">Continue with Google</button>
    <div id="status" class="status">Ready to authenticate with Firebase Cloud.</div>
    <div class="meta" id="metaLine"></div>
  </div>
  <script type="module">
    import { initializeApp } from 'https://www.gstatic.com/firebasejs/11.6.0/firebase-app.js';
    import {
      getAuth,
      GoogleAuthProvider,
      signInWithPopup,
      signInWithRedirect,
      getRedirectResult
    } from 'https://www.gstatic.com/firebasejs/11.6.0/firebase-auth.js';

    const BOOT = ${bootPayload};
    const statusEl = document.getElementById('status');
    const btn = document.getElementById('googleBtn');
    const metaLine = document.getElementById('metaLine');
    metaLine.textContent = 'Project: ' + BOOT.firebaseConfig.projectId + ' · DB: ' + BOOT.firestoreDatabaseId;

    function setStatus(text, cls) {
      statusEl.textContent = text;
      statusEl.className = 'status' + (cls ? ' ' + cls : '');
    }

    const app = initializeApp(BOOT.firebaseConfig);
    const auth = getAuth(app);
    const provider = new GoogleAuthProvider();
    provider.setCustomParameters({ prompt: 'select_account' });

    async function deliverSession(user) {
      setStatus('Verifying Firebase session token...', '');
      const idToken = await user.getIdToken(true);
      const payload = {
        sessionId: BOOT.sessionId,
        idToken,
        refreshToken: user.refreshToken || '',
        uid: user.uid || '',
        email: user.email || '',
        displayName: user.displayName || '',
        emailVerified: Boolean(user.emailVerified),
      };

      let relayed = false;
      if (BOOT.sessionId) {
        try {
          const r = await fetch('/api/firebase-auth/complete', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(payload),
          });
          if (r.ok) relayed = true;
        } catch {}
      }

      if (BOOT.callbackUrl) {
        try {
          const r2 = await fetch(BOOT.callbackUrl, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(payload),
          });
          if (r2.ok) relayed = true;
        } catch {}
      }

      if (relayed) {
        setStatus(
          'Signed in as ' + (payload.email || payload.uid) + '. You can close this browser tab and return to SOLAR PLANNER PRO — direct Firestore sync is now active!',
          'ok'
        );
        btn.disabled = true;
        btn.textContent = 'Connected to SOLAR PLANNER PRO';
      } else {
        setStatus(
          'Signed in as ' + (payload.email || payload.uid) + ', but could not reach the app relay automatically. Keep the PRO server running and retry.',
          'err'
        );
      }
    }

    // Handle redirect flow completion (useful on mobile browsers if popup was blocked)
    getRedirectResult(auth)
      .then((res) => {
        if (res && res.user) {
          deliverSession(res.user);
        }
      })
      .catch((err) => {
        setStatus('Sign-in failed: ' + (err && err.message ? err.message : String(err)), 'err');
      });

    btn.addEventListener('click', async () => {
      btn.disabled = true;
      setStatus('Opening Google Sign-In...', '');
      try {
        const res = await signInWithPopup(auth, provider);
        if (res && res.user) {
          await deliverSession(res.user);
        } else {
          btn.disabled = false;
          setStatus('Google Sign-In did not return a user.', 'err');
        }
      } catch (err) {
        const code = err && err.code ? String(err.code) : '';
        if (code === 'auth/popup-blocked') {
          setStatus('Popup was blocked — redirecting to Google Sign-In...', '');
          await signInWithRedirect(auth, provider);
          return;
        }
        btn.disabled = false;
        setStatus('Sign-in error: ' + (err && err.message ? err.message : String(err)), 'err');
      }
    });
  </script>
</body>
</html>`;
}

export function registerFirebaseAuthBridgeRoutes(app: Express): void {
  const config = loadFirebaseConfig();

  app.get('/api/firebase-auth/config', (_req: Request, res: Response) => {
    res.json({
      ok: true,
      appName: 'SOLAR PLANNER PRO',
      projectId: config.projectId,
      authDomain: config.authDomain,
      firestoreDatabaseId: config.firestoreDatabaseId,
    });
  });

  app.get('/firebase-auth-bridge', (req: Request, res: Response) => {
    const rawSession = String(req.query.session || '').trim();
    const sessionId = SESSION_ID_RE.test(rawSession) ? rawSession : '';
    const callbackUrl = validateLoopbackCallback(String(req.query.callback || ''));
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.setHeader('Cache-Control', 'no-store');
    res.send(renderFirebaseBridgeHtml({ config, sessionId, callbackUrl }));
  });

  app.post('/api/firebase-auth/complete', async (req: Request, res: Response) => {
    pruneExpiredSessions();
    const body = (req.body || {}) as Record<string, unknown>;
    const sessionId = String(body.sessionId || '').trim();
    const idToken = String(body.idToken || '').trim();
    const refreshToken = String(body.refreshToken || '').trim();

    if (!SESSION_ID_RE.test(sessionId)) {
      res.status(400).json({ ok: false, error: 'Invalid auth session ID.' });
      return;
    }
    if (idToken.length < 40 || idToken.length > 8192) {
      res.status(400).json({ ok: false, error: 'Invalid Firebase ID token.' });
      return;
    }

    let uid = String(body.uid || '').trim();
    let email = String(body.email || '').trim();
    let displayName = String(body.displayName || '').trim();
    let emailVerified = Boolean(body.emailVerified);

    // Server-side verification against Firebase Identity Toolkit accounts:lookup
    try {
      const verifyResp = await fetch(
        `https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${encodeURIComponent(config.apiKey)}`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ idToken }),
        }
      );
      if (!verifyResp.ok) {
        res.status(401).json({ ok: false, error: 'Firebase ID token verification failed.' });
        return;
      }
      const verified = (await verifyResp.json()) as {
        users?: Array<{
          localId?: string;
          email?: string;
          displayName?: string;
          emailVerified?: boolean;
        }>;
      };
      const user = verified.users?.[0];
      if (!user || !user.localId) {
        res.status(401).json({ ok: false, error: 'Firebase account not found for token.' });
        return;
      }
      uid = user.localId;
      email = user.email || email;
      displayName = user.displayName || displayName;
      emailVerified = Boolean(user.emailVerified);
    } catch {
      res.status(502).json({ ok: false, error: 'Could not reach Firebase Auth to verify token.' });
      return;
    }

    completedSessions.set(sessionId, {
      createdAt: Date.now(),
      idToken,
      refreshToken,
      uid,
      email,
      displayName,
      emailVerified,
    });

    res.json({ ok: true, uid, email, emailVerified });
  });

  app.get('/api/firebase-auth/poll', (req: Request, res: Response) => {
    pruneExpiredSessions();
    const sessionId = String(req.query.session || '').trim();
    if (!SESSION_ID_RE.test(sessionId)) {
      res.status(400).json({ ok: false, error: 'Invalid auth session ID.' });
      return;
    }
    const found = completedSessions.get(sessionId);
    if (!found) {
      res.json({ ok: true, ready: false });
      return;
    }
    // Single-use relay: remove immediately after Flutter consumes it
    completedSessions.delete(sessionId);
    res.setHeader('Cache-Control', 'no-store');
    res.json({
      ok: true,
      ready: true,
      idToken: found.idToken,
      refreshToken: found.refreshToken,
      uid: found.uid,
      email: found.email,
      displayName: found.displayName,
      emailVerified: found.emailVerified,
    });
  });
}
