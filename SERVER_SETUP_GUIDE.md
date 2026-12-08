# Solar Planner — Standalone Server & Flutter Setup Guide

This archive contains **both**:
1. **Completed Flutter & Dart Application** (`lib/`, `test/`, `.github/workflows/build.yml`) — supports Android, Windows Desktop (full-screen sidebar layout), Web, and iOS.
2. **Brand-New Standalone Backend Server** (`server/`) — independent Express + TypeScript API server providing live LT & HT (11kV/33kV) DISCOM bill fetching, APEPDCL 12-month history, inverter OEM cloud portal sync, NASA POWER solar irradiance, OSM/satellite roof auto-detection, Gemini AI rooftop survey, and Admin Directory persistence.

---

## 1. Run the Standalone Server Locally (Windows / Mac / Linux)

> **Windows PowerShell tip**: Use `npm.cmd` (instead of `npm`) if PowerShell script execution is disabled.

```powershell
cd server
copy .env.example .env
npm.cmd install
npm.cmd start
```

Verify the server is running:
- Open `http://localhost:3000/api/health` in your browser.
- You should see `{ "ok": true, "status": "ok", "service": "solar-planner-standalone-api", ... }`.

---

## 2. Deploy the Standalone Server to Render (Free Tier / Production)

1. Push this repository (including the `server/` folder) to GitHub.
2. Go to [Render](https://render.com) -> **New** -> **Blueprint** (or **Web Service**).
3. Render automatically reads `server/render.yaml` (`rootDir: server`, `buildCommand: npm install`, `startCommand: npm start`, health check `/api/health`).
4. Add optional environment variables in Render Dashboard:
   - `ALLOWED_ORIGINS` = `*`
   - `GEMINI_API_KEY` = *(optional, for AI roof survey)*
   - `GOOGLE_MAPS_API_KEY` = *(optional, for Google satellite tiles)*
5. Copy your live Render URL, e.g. `https://solar-planner-api.onrender.com`.

### Alternative: Deploy via Docker / Google Cloud Run

```bash
cd server
gcloud run deploy solar-planner-api \
  --source . \
  --region asia-south1 \
  --allow-unauthenticated \
  --set-env-vars ALLOWED_ORIGINS=*
```

---

## 3. Connect the Flutter App to Your Standalone Server

You can connect in **either** of two ways:

### Option A — Inside the App (No Rebuild Needed)
1. Open the Flutter app -> tap **Settings** -> **Display** tab.
2. Scroll to **Standalone Backend Server**.
3. Enter your server URL (e.g. `http://localhost:3000` on Windows, `http://<your-lan-ip>:3000` on Android LAN, or `https://solar-planner-api.onrender.com`).
4. Tap **Test Connection** -> **Save**.

### Option B — Bake the Default Server URL at Build Time
```bash
# Windows Desktop EXE
flutter build windows --release --dart-define=SOLAR_API_BASE_URL=https://solar-planner-api.onrender.com

# Android APK
flutter build apk --release --dart-define=SOLAR_API_BASE_URL=https://solar-planner-api.onrender.com

# Flutter Web
flutter build web --release --dart-define=SOLAR_API_BASE_URL=https://solar-planner-api.onrender.com
```

---

## 4. What Was Fixed & Completed in Flutter

| Area | Improvement |
|---|---|
| **HTTP 428 CAPTCHA Fix** | Fixed `_fetchUscViaBackend()` so TGSPDCL live CAPTCHA challenges (`HTTP 428`) are parsed and displayed instead of discarded as errors. |
| **HT (11kV/33kV) Support** | Added alphanumeric HT service code detection (`HBG001`, `VSP023`, etc.), LT/HT mode chips, TGSPDCL & APEPDCL HT direct/backend fetchers, and `CMD kVA` / `RMD kVA` / `PF` / `Voltage` display. |
| **APEPDCL 12-Month History** | Upgraded `_fetchApepdclDirect()` to query multi-endpoint LT (`getBillHistory`, `getBillDetails`, `getChatboxBill`) and HT (`viewHTBillDetailsMain`, `getHTBillHistory`, `getHTBillDetails`). |
| **Full-Screen Desktop / Windows Layout** | Added adaptive `_DesktopSidebar` (`width >= 900`) with full-screen workspace while keeping the mobile bottom `_NavBar` on phones (`width < 900`). |
| **Admin Portal & Dynamic Directory** | Added `UserRole.admin`, `AdminDirectoryStore`, and `AdminPortalPage` for creating/editing/disabling Customers & Employees, assigning single plants, and syncing with `/api/local-directory`. |
| **Windows CI Build** | Added `windows` release EXE build job to `.github/workflows/build.yml`. |

### Default Login Credentials
- **Customer**: Mobile `9052840543` · OTP `121026`
- **Employee**: Mobile `9533334645` · OTP `012027`
- **Admin Portal**: Tap **Admin Portal** (or tap the Sun logo 5 times on Sign In) -> Mobile `9999999999` · PIN `202600`
