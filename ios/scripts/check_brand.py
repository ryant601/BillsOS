"""Run with --generate after approving both 1024px masters. Requires ImageMagick for generation only."""
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
phone = root / 'BillsOS/Assets.xcassets'
mac = root / 'BillsOSMac/Assets.xcassets'
catalog = mac / 'MacAppIcon.appiconset'
master = catalog / 'AppIcon.png'
mobile = phone / 'AppIcon.appiconset/AppIcon.png'
marks = [folder / 'SparedayMark.imageset/Mark.png' for folder in (phone, mac)]
manifest = root / 'Tests/brand-hashes.json'
generate = '--generate' in sys.argv

def verify_png(path, pixels):
    data = path.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack('>II', data[16:24]) != (pixels, pixels):
        raise SystemExit(f'Invalid icon dimensions: {path}')
    return hashlib.sha256(data).hexdigest()

hashes = {'iPhone': verify_png(mobile, 1024)}
entries = []
for size in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        pixels = size * scale
        icon = master if pixels == 1024 else catalog / f'Icon-{size}@{scale}x.png'
        if generate and icon != master:
            subprocess.run([shutil.which('magick') or 'convert', str(master), '-resize', f'{pixels}x{pixels}', '-strip', 'PNG32:' + str(icon)], check=True)
        hashes[icon.name] = verify_png(icon, pixels)
        entries.append(dict(filename=icon.name, idiom='mac', scale=f'{scale}x', size=f'{size}x{size}'))
contents = catalog / 'Contents.json'
if generate:
    for path in marks:
        shutil.copyfile(mobile, path)
    contents.write_text(json.dumps(dict(images=entries, info=dict(author='xcode', version=1)), indent=2)+'\n')
    manifest.write_text(json.dumps(hashes, indent=2, sort_keys=True)+'\n')
if json.loads(contents.read_text())['images'] != entries or json.loads(manifest.read_text()) != hashes:
    raise SystemExit('Icon set changed. Review both masters and run python3 ios/scripts/check_brand.py --generate')
for path in marks:
    if path.read_bytes() != mobile.read_bytes() or json.loads((path.parent / 'Contents.json').read_text())['images'][0]['filename'] != path.name:
        raise SystemExit(f'In-app monogram differs from app icon: {path}')
if json.loads((mobile.parent / 'Contents.json').read_text())['images'][0]['filename'] != mobile.name:
    raise SystemExit('Unexpected iPhone icon mapping')
project = (root / 'Spareday.xcodeproj/project.pbxproj').read_text()
for sdk, name in [('iphoneos','AppIcon'), ('macosx','MacAppIcon')]:
    if sum(f'SDKROOT = {sdk};' in row and f'ASSETCATALOG_COMPILER_APPICON_NAME = {name};' in row for row in project.splitlines()) != 2:
        raise SystemExit(f'Check Debug and Release icon assignments for {sdk}')
print('Spareday icons verified for both Xcode targets, ten Mac slots and two in-app marks.')

dark = mobile.parent / 'Dark.png'
verify_png(dark, 1024)
verify_png(mac / 'SparedayNight.imageset/Mark.png', 1024)
variants = json.loads((mobile.parent / 'Contents.json').read_text())['images']
assert any(item.get('filename') == dark.name and
           dict(appearance='luminosity', value='dark') in item.get('appearances', [])
           for item in variants), 'Missing dark iPhone icon'
