import re
from pathlib import Path

p = Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text(encoding='utf-8')
if 'android.permission.INTERNET' not in s:
    s = s.replace('<application', '<uses-permission android:name="android.permission.INTERNET"/>\n    <application', 1)
s, n = re.subn(r'android:label="[^"]*"', 'android:label="اتواصل معانا" android:allowBackup="false"', s, count=1)
assert n == 1, 'label not found in manifest'
p.write_text(s, encoding='utf-8')
