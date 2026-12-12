import json
import os
import re
from pathlib import Path
from xml.sax.saxutils import escape

PACKAGE = 'com.mazen.mazen_chat'

p = Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text(encoding='utf-8')
for name in ['INTERNET', 'RECORD_AUDIO', 'POST_NOTIFICATIONS', 'ACCESS_COARSE_LOCATION']:
    if f'android.permission.{name}' not in s:
        s = s.replace('<application', f'<uses-permission android:name="android.permission.{name}"/>\n    <application', 1)
s, n = re.subn(r'android:label="[^"]*"', 'android:label="اتواصل معانا" android:allowBackup="false"', s, count=1)
assert n == 1, 'label not found in manifest'
p.write_text(s, encoding='utf-8')

# Install the custom MAZEN TECH speech-bubble launcher icon.
import shutil
icon_source = Path('assets/branding')
for density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']:
    target = Path(f'android/app/src/main/res/mipmap-{density}')
    target.mkdir(parents=True, exist_ok=True)
    source_icon = icon_source / f'ic_launcher_{density}.png'
    shutil.copyfile(source_icon, target / 'ic_launcher.png')
    shutil.copyfile(source_icon, target / 'ic_launcher_round.png')

# Same string resources the google-services Gradle plugin would generate.
config = Path('google-services.json')
if not config.exists():
    print('::warning::google-services.json is missing, notifications are disabled')
else:
    data = json.loads(config.read_text(encoding='utf-8'))
    client = next((c for c in data['client']
                   if c['client_info']['android_client_info']['package_name'] == PACKAGE), None)
    if client is None:
        raise SystemExit(f'google-services.json must be for the package {PACKAGE}')
    values = {
        'google_app_id': client['client_info']['mobilesdk_app_id'],
        'google_api_key': client['api_key'][0]['current_key'],
        'gcm_defaultSenderId': data['project_info']['project_number'],
        'project_id': data['project_info']['project_id'],
    }
    out = Path('android/app/src/main/res/values/firebase.xml')
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('<resources>\n' + ''.join(
        f'    <string name="{k}" translatable="false">{escape(v)}</string>\n' for k, v in values.items())
        + '</resources>\n', encoding='utf-8')

# Fixed release signing key (so updates install over the old app).
if os.environ.get('KS_PATH'):
    gradle = Path('android/app/build.gradle.kts')
    g = gradle.read_text(encoding='utf-8')
    assert 'signingConfigs.getByName("debug")' in g and 'buildTypes {' in g, 'unexpected build.gradle.kts'
    g = g.replace('buildTypes {', """signingConfigs {
        create("release") {
            storeFile = file(System.getenv("KS_PATH"))
            storePassword = System.getenv("KS_PASSWORD")
            keyAlias = "release"
            keyPassword = System.getenv("KS_PASSWORD")
        }
    }
    buildTypes {""", 1)
    g = g.replace('signingConfigs.getByName("debug")', 'signingConfigs.getByName("release")', 1)
    gradle.write_text(g, encoding='utf-8')
