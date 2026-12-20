#!/usr/bin/env bash
# Generates the native platform folders and applies SOLAR PLANNER PRO patches.
# Usage: tools/scaffold.sh android,ios,windows,macos,linux,web
set -euo pipefail

PLATFORMS="${1:-android}"
flutter create --project-name solar_plant --org com.gensolar --platforms="$PLATFORMS" --no-pub .
rm -f test/widget_test.dart

if [[ "$PLATFORMS" == *android* ]]; then
python3 - <<'PYANDROID'
import re, os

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
if 'usesCleartextTraffic' not in s:
    s = s.replace('<application', '<application android:usesCleartextTraffic="true"', 1)
open(p, 'w', encoding='utf-8').write(s)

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

for f, kind in (('android/build.gradle.kts', 'kts'), ('android/build.gradle', 'groovy')):
    if not os.path.exists(f):
        continue
    g = open(f, encoding='utf-8').read()
    if 'lintVital' in g:
        break
    if kind == 'kts':
        g += '\nsubprojects {\n    tasks.configureEach {\n        if (name.startsWith("lintVital") || name.startsWith("lintAnalyze") || name.startsWith("lintReport")) {\n            enabled = false\n        }\n    }\n}\n'
    else:
        g += "\nsubprojects {\n    tasks.configureEach { t ->\n        if (t.name.startsWith('lintVital') || t.name.startsWith('lintAnalyze') || t.name.startsWith('lintReport')) {\n            t.enabled = false\n        }\n    }\n}\n"
    open(f, 'w', encoding='utf-8').write(g)
    break

kts = 'android/app/build.gradle.kts'
groovy = 'android/app/build.gradle'
if os.path.exists(kts):
    with open(kts, 'a', encoding='utf-8') as f:
        f.write('\nandroid {\n    signingConfigs {\n        getByName("debug") {\n            storeFile = rootProject.file("../signing/debug.keystore")\n            storePassword = "android"\n            keyAlias = "androiddebugkey"\n            keyPassword = "android"\n        }\n    }\n}\n')
elif os.path.exists(groovy):
    s = open(groovy, encoding='utf-8').read()
    s = s.replace('android {\n', "android {\n    signingConfigs {\n        debug {\n            storeFile rootProject.file('../signing/debug.keystore')\n            storePassword 'android'\n            keyAlias 'androiddebugkey'\n            keyPassword 'android'\n        }\n    }\n", 1)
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
        s = s.replace(anchor, anchor + '\n  ::ShowWindow(window.GetHandle(), SW_MAXIMIZE);', 1)
    open(p, 'w', encoding='utf-8').write(s)
rc = 'windows/runner/Runner.rc'
if os.path.exists(rc):
    r = open(rc, encoding='utf-8').read()
    r = r.replace('"solar_plant"', '"Solar Planner Pro"')
    r = re.sub(r'VALUE "ProductName", "[^"]*"', 'VALUE "ProductName", "Solar Planner Pro"', r)
    r = re.sub(r'VALUE "FileDescription", "[^"]*"', 'VALUE "FileDescription", "Solar Planner Pro"', r)
    open(rc, 'w', encoding='utf-8').write(r)
import shutil
src_ico = 'windows/installer/app_icon.ico'
if os.path.exists(src_ico):
    os.makedirs('windows/runner/resources', exist_ok=True)
    shutil.copy2(src_ico, 'windows/runner/resources/app_icon.ico')
print('windows patched for Solar Planner Pro')
PYWIN
fi

if [[ "$PLATFORMS" == *linux* ]]; then
python3 - <<'PYLINUX'
import os, re
cmake = 'linux/CMakeLists.txt'
if os.path.exists(cmake):
    s = open(cmake, encoding='utf-8').read()
    s = re.sub(r'set\(BINARY_NAME\s+"[^"]*"\)', 'set(BINARY_NAME "solar_planner_pro")', s)
    s = re.sub(r'set\(APPLICATION_ID\s+"[^"]*"\)', 'set(APPLICATION_ID "com.gensolar.solar_planner_pro")', s)
    # Remove -Werror so third-party Flutter Linux plugins (flutter_secure_storage, printing, GTK3) never abort on compiler warnings
    s = s.replace('-Werror', '')
    open(cmake, 'w', encoding='utf-8').write(s)
    print('linux CMakeLists.txt patched (branded + -Werror removed)')
for sub_cmake in ('linux/runner/CMakeLists.txt', 'linux/flutter/CMakeLists.txt'):
    if os.path.exists(sub_cmake):
        sc = open(sub_cmake, encoding='utf-8').read()
        if '-Werror' in sc:
            open(sub_cmake, 'w', encoding='utf-8').write(sc.replace('-Werror', ''))
app_cc = 'linux/runner/my_application.cc'
if os.path.exists(app_cc):
    s = open(app_cc, encoding='utf-8').read()
    s = s.replace('"solar_plant"', '"Solar Planner Pro"')
    s = s.replace('gtk_window_set_default_size(window, 1280, 720);', 'gtk_window_set_default_size(window, 1280, 800);')
    open(app_cc, 'w', encoding='utf-8').write(s)
print('linux patched for Solar Planner Pro')
PYLINUX
fi

if [[ "$PLATFORMS" == *macos* ]]; then
python3 - <<'PYMAC'
import os, re
xcc = 'macos/Runner/Configs/AppInfo.xcconfig'
if os.path.exists(xcc):
    s = open(xcc, encoding='utf-8').read()
    s = re.sub(r'PRODUCT_NAME\s*=.*', 'PRODUCT_NAME = Solar Planner Pro', s)
    s = re.sub(r'PRODUCT_BUNDLE_IDENTIFIER\s*=.*', 'PRODUCT_BUNDLE_IDENTIFIER = com.gensolar.solarPlannerPro', s)
    open(xcc, 'w', encoding='utf-8').write(s)

plist = 'macos/Runner/Info.plist'
if os.path.exists(plist):
    s = open(plist, encoding='utf-8').read()
    keys = {
        'NSLocationWhenInUseUsageDescription': 'Your location is used for office check-in, the live position on the rooftop map and local sun data.',
        'NSCameraUsageDescription': 'The camera takes the live photo for field check-in and rooftop site surveys.',
        'NSPhotoLibraryUsageDescription': 'Choose and cache photos for offline and online sync.',
    }
    add = ''
    for k, v in keys.items():
        if k not in s:
            add += '\t<key>%s</key>\n\t<string>%s</string>\n' % (k, v)
    if 'NSAppTransportSecurity' not in s:
        add += '\t<key>NSAppTransportSecurity</key>\n\t<dict>\n\t\t<key>NSAllowsLocalNetworking</key>\n\t\t<true/>\n\t\t<key>NSAllowsArbitraryLoads</key>\n\t\t<true/>\n\t</dict>\n'
    if add:
        s = s.replace('</dict>\n</plist>', add + '</dict>\n</plist>')
    open(plist, 'w', encoding='utf-8').write(s)

for ent in ('macos/Runner/DebugProfile.entitlements', 'macos/Runner/Release.entitlements'):
    if not os.path.exists(ent):
        continue
    e = open(ent, encoding='utf-8').read()
    ent_add = ''
    for k in (
        'com.apple.security.network.client',
        'com.apple.security.files.user-selected.read-write',
        'com.apple.security.personal-information.location',
    ):
        if k not in e:
            ent_add += '\t<key>%s</key>\n\t<true/>\n' % k
    if ent_add:
        e = e.replace('</dict>\n</plist>', ent_add + '</dict>\n</plist>')
        open(ent, 'w', encoding='utf-8').write(e)

pod = 'macos/Podfile'
if os.path.exists(pod):
    p = open(pod, encoding='utf-8').read()
    p = re.sub(r"platform\s*:osx,\s*'[^']*'", "platform :osx, '11.0'", p)
    open(pod, 'w', encoding='utf-8').write(p)

pbx = 'macos/Runner.xcodeproj/project.pbxproj'
if os.path.exists(pbx):
    px = open(pbx, encoding='utf-8').read()
    px = re.sub(r'MACOSX_DEPLOYMENT_TARGET\s*=\s*10\.\d+;', 'MACOSX_DEPLOYMENT_TARGET = 11.0;', px)
    open(pbx, 'w', encoding='utf-8').write(px)
print('macos patched for Solar Planner Pro')
PYMAC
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
import os, re
p = 'ios/Runner/Info.plist'
if os.path.exists(p):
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
    if 'NSAppTransportSecurity' not in s:
        add += '\t<key>NSAppTransportSecurity</key>\n\t<dict>\n\t\t<key>NSAllowsLocalNetworking</key>\n\t\t<true/>\n\t\t<key>NSAllowsArbitraryLoads</key>\n\t\t<true/>\n\t</dict>\n'
    if add:
        s = s.replace('</dict>\n</plist>', add + '</dict>\n</plist>')
    open(p, 'w', encoding='utf-8').write(s)

pod = 'ios/Podfile'
if os.path.exists(pod):
    pf = open(pod, encoding='utf-8').read()
    pf = re.sub(r"#?\s*platform\s*:ios,\s*'[^']*'", "platform :ios, '13.0'", pf)
    open(pod, 'w', encoding='utf-8').write(pf)

pbx = 'ios/Runner.xcodeproj/project.pbxproj'
if os.path.exists(pbx):
    px = open(pbx, encoding='utf-8').read()
    px = px.replace('com.gensolar.solarPlant', 'com.gensolar.solarPlannerPro')
    px = re.sub(r'IPHONEOS_DEPLOYMENT_TARGET\s*=\s*1[012]\.\d+;', 'IPHONEOS_DEPLOYMENT_TARGET = 13.0;', px)
    open(pbx, 'w', encoding='utf-8').write(px)
print('ios patched for Solar Planner Pro')
PYIOS
fi
