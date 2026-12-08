#!/usr/bin/env bash
# Generates the native platform folders and applies SOLAR PLANNER PRO patches.
# Usage: tools/scaffold.sh android,ios,windows,web
set -euo pipefail

PLATFORMS="${1:-android}"
flutter create --project-name solar_plant --org com.gensolar --platforms="$PLATFORMS" --no-pub .
rm -f test/widget_test.dart

if [[ "$PLATFORMS" == *android* ]]; then
python3 - <<'PYANDROID'
import re, os

# ---- manifest: internet access, storage/media cache access, link opening, app name ----
p = 'android/app/src/main/AndroidManifest.xml'
s = open(p, encoding='utf-8').read()
s = re.sub(r'android:label="[^"]*"', 'android:label="Solar Planner Pro"', s, count=1)
extra = """
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
    <uses-permission android:name="android.permission.CAMERA"/>
    <uses-permission android:name="android.permission.READ_MEDIA_IMAGES"/>
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-feature android:name="android.hardware.camera" android:required="false"/>
    <uses-feature android:name="android.hardware.location.gps" android:required="false"/>
    <queries>
        <intent>
            <action android:name="android.intent.action.VIEW"/>
            <data android:scheme="https"/>
        </intent>
        <intent>
            <action android:name="android.media.action.IMAGE_CAPTURE"/>
        </intent>
    </queries>"""
if 'android.permission.ACCESS_COARSE_LOCATION' not in s:
    s = re.sub(r'(<manifest[^>]*>)', lambda m: m.group(1) + extra, s, count=1)
open(p, 'w', encoding='utf-8').write(s)

# ---- distinct applicationId so Solar Planner & Solar Planner Pro install side-by-side ----
for f in ('android/app/build.gradle.kts', 'android/app/build.gradle'):
    if not os.path.exists(f):
        continue
    g = open(f, encoding='utf-8').read()
    g2 = g.replace('applicationId = "com.gensolar.solar_plant"', 'applicationId = "com.gensolar.solar_planner_pro"')
    g2 = g2.replace('applicationId "com.gensolar.solar_plant"', 'applicationId "com.gensolar.solar_planner_pro"')
    g2 = re.sub(r'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = maxOf(flutter.minSdkVersion, 24)', g2)
    g2 = re.sub(r'minSdkVersion\s+flutter\.minSdkVersion', 'minSdkVersion Math.max(flutter.minSdkVersion, 24)', g2)
    if g2 != g:
        open(f, 'w', encoding='utf-8').write(g2)
        print('android gradle updated in', f)

# ---- switch release lint tasks off to avoid third-party plugin lintVital crashes ----
for f, kind in (('android/build.gradle.kts', 'kts'), ('android/build.gradle', 'groovy')):
    if not os.path.exists(f):
        continue
    g = open(f, encoding='utf-8').read()
    if 'lintVital' in g:
        break
    if kind == 'kts':
        g += """
subprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital") || name.startsWith("lintAnalyze") || name.startsWith("lintReport")) {
            enabled = false
        }
    }
}
"""
    else:
        g += """
subprojects {
    tasks.configureEach { t ->
        if (t.name.startsWith('lintVital') || t.name.startsWith('lintAnalyze') || t.name.startsWith('lintReport')) {
            t.enabled = false
        }
    }
}
"""
    open(f, 'w', encoding='utf-8').write(g)
    print('release lint switched off in', f)
    break

# ---- fixed debug keystore signing so updates install over old versions ----
kts = 'android/app/build.gradle.kts'
groovy = 'android/app/build.gradle'
if os.path.exists(kts):
    with open(kts, 'a', encoding='utf-8') as f:
        f.write("""
android {
    signingConfigs {
        getByName("debug") {
            storeFile = rootProject.file("../signing/debug.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }
}
""")
elif os.path.exists(groovy):
    s = open(groovy, encoding='utf-8').read()
    s = s.replace('android {\n', """android {
    signingConfigs {
        debug {
            storeFile rootProject.file('../signing/debug.keystore')
            storePassword 'android'
            keyAlias 'androiddebugkey'
            keyPassword 'android'
        }
    }
""", 1)
    open(groovy, 'w', encoding='utf-8').write(s)
else:
    raise SystemExit('No android/app/build.gradle(.kts) found')
print('android patched for Solar Planner Pro')
PYANDROID
fi

if [[ "$PLATFORMS" == *windows* ]]; then
python3 - <<'PYWIN'
import os, re

p = 'windows/runner/main.cpp'
if os.path.exists(p):
    s = open(p, encoding='utf-8').read()
    s = s.replace('L"solar_plant"', 'L"Solar Planner Pro"')
    anchor = '  window.SetQuitOnClose(true);'
    if 'SW_MAXIMIZE' not in s and anchor in s:
        s = s.replace(anchor, anchor + '\n  // Open full screen: the app fills the whole desktop window.\n  ::ShowWindow(window.GetHandle(), SW_MAXIMIZE);', 1)
    open(p, 'w', encoding='utf-8').write(s)
    print('windows main.cpp patched for Solar Planner Pro')

rc = 'windows/runner/Runner.rc'
if os.path.exists(rc):
    r = open(rc, encoding='utf-8').read()
    r = r.replace('"solar_plant"', '"Solar Planner Pro"')
    r = re.sub(r'VALUE "ProductName", "[^"]*"', 'VALUE "ProductName", "Solar Planner Pro"', r)
    r = re.sub(r'VALUE "FileDescription", "[^"]*"', 'VALUE "FileDescription", "Solar Planner Pro"', r)
    open(rc, 'w', encoding='utf-8').write(r)
    print('windows Runner.rc patched for Solar Planner Pro')
PYWIN
fi

if [[ "$PLATFORMS" == *web* ]]; then
python3 - <<'PYWEB'
import os, re, json

idx = 'web/index.html'
if os.path.exists(idx):
    s = open(idx, encoding='utf-8').read()
    s = re.sub(r'<title>[^<]*</title>', '<title>Solar Planner Pro</title>', s, count=1)
    s = re.sub(r'apple-mobile-web-app-title" content="[^"]*"', 'apple-mobile-web-app-title" content="Solar Planner Pro"', s)
    open(idx, 'w', encoding='utf-8').write(s)

mf = 'web/manifest.json'
if os.path.exists(mf):
    try:
        j = json.loads(open(mf, encoding='utf-8').read())
        j['name'] = 'Solar Planner Pro'
        j['short_name'] = 'SolarPlannerPro'
        j['description'] = 'Solar Planner Pro - Multi-platform Solar EPC, O&M, DISCOM, Firebase & Inverter Suite'
        open(mf, 'w', encoding='utf-8').write(json.dumps(j, indent=2))
    except Exception:
        pass
print('web patched for Solar Planner Pro')
PYWEB
fi

if [[ "$PLATFORMS" == *ios* ]]; then
python3 - <<'PYIOS'
import re
p = 'ios/Runner/Info.plist'
s = open(p, encoding='utf-8').read()
s = re.sub(r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)', r'\1Solar Planner Pro\2', s)
keys = {
    'NSLocationWhenInUseUsageDescription': 'Your location is used for office check-in, the live position on the rooftop map and local sun data.',
    'NSCameraUsageDescription': 'The camera takes the live photo for field check-in and the employee profile picture.',
    'NSPhotoLibraryUsageDescription': 'Choose and cache photos for offline and online sync.',
    'NSPhotoLibraryAddUsageDescription': 'Save cached photos and quotations safely on your device.',
}
add = ''
for k, v in keys.items():
    if k not in s:
        add += '\t<key>%s</key>\n\t<string>%s</string>\n' % (k, v)
if add:
    s = s.replace('</dict>\n</plist>', add + '</dict>\n</plist>')
open(p, 'w', encoding='utf-8').write(s)
print('ios patched for Solar Planner Pro')
PYIOS
fi
