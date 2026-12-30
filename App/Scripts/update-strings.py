"""从编译产物（*.stringsdata）读出 App 的全部字符串，合并 Scripts/zh.json 的中文翻译，
写成 OpenBean/Resources/Localizable.xcstrings。xcodebuild 不会自动更新字符串目录，改了界面文案后：
  xcodebuild … build && python3 -I Scripts/update-strings.py
iOS 版（bin/build-ios 之后）：python3 -I Scripts/update-strings.py --ios，写 Mobile/Resources/Localizable.xcstrings。
两个目录共用 Scripts/zh.json 的翻译。
"""
import glob, json, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
ios = '--ios' in sys.argv[1:]
if ios:
    candidates = [
        root / 'build-ios-device/Build/Intermediates.noindex/OpenBean.build',
        root / 'build-ios/Build/Intermediates.noindex/OpenBean.build',
    ]
    existing = [p for p in candidates if any(p.glob('*/OpenBeanMobile.build/Objects-normal/*/*.stringsdata'))]
    chosen = max(existing, key=lambda p: max(f.stat().st_mtime for f in p.glob('*/OpenBeanMobile.build/Objects-normal/*/*.stringsdata'))) if existing else candidates[1]
    pattern = str(chosen / '*/OpenBeanMobile.build/Objects-normal/*/*.stringsdata')
else:
    pattern = str(root / 'build/Build/Intermediates.noindex/OpenBean.build/*/OpenBean.build/Objects-normal/*/*.stringsdata')
keys = set()
for f in glob.glob(pattern):
    for entries in json.load(open(f)).get('tables', {}).values():
        keys.update(e['key'] for e in entries)
zh = json.load(open(root / 'Scripts/zh.json'))
missing = sorted(k for k in keys if k not in zh)
cat = {"sourceLanguage": "en", "version": "1.0", "strings": {}}
for k in sorted(keys):
    entry = {}
    if k in zh:
        entry["localizations"] = {"zh-Hans": {"stringUnit": {"state": "translated", "value": zh[k]}}}
    cat["strings"][k] = entry
out = root / ('Mobile' if ios else 'OpenBean') / 'Resources/Localizable.xcstrings'
out.write_text(json.dumps(cat, ensure_ascii=False, indent=2) + "\n")
print(f"{len(keys)} 条，缺中文 {len(missing)} 条")
for k in missing: print("  缺：", repr(k))
sys.exit(1 if missing else 0)
