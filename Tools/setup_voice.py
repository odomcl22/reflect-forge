"""Restore the pinned on-device English recognition assets for a source build."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--offline',action='store_true',help='Only restore assets from the bundled app.')
parser.add_argument('--check',action='store_true',help='Verify source assets without making changes.')
args=parser.parse_args()
root=Path(__file__).resolve().parents[1]
app=root/'build/Reflect Forge.app/Contents'
assets=root/'Voice'
spec=json.loads((assets/'manifest.json').read_text())

def verify(path,expected):
    if not path.is_file() or path.is_symlink():
        return False
    digest=hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda:f.read(1024*1024),b''):
            digest.update(chunk)
    return digest.hexdigest()==expected

def fetch(path,meta):
    if args.offline:
        raise SystemExit('The local speech files are incomplete. Run Setup Voice.command, then rebuild.')
    print('Fetching',path.name,flush=True)
    subprocess.run(['/usr/bin/curl','-fsSL','--retry','2','--proto','=https','--max-time','300',
                    '-o',str(path),meta['url']],check=True)
    if not verify(path,meta['sha256']):
        raise SystemExit('Checksum mismatch for '+path.name)

with tempfile.TemporaryDirectory(dir=assets) as folder:
    scratch=Path(folder)
    wheel=scratch/'moonshine.whl'
    for name,meta in spec['files'].items():
        dst=assets/name
        if verify(dst,meta['sha256']) or ('signed' in meta and verify(dst,meta['signed'])):
            continue
        if args.check:
            raise SystemExit('Missing or changed voice file '+str(dst))
        if dst.exists() or dst.is_symlink():
            raise SystemExit('Unexpected existing file. Inspect before replacing '+str(dst))
        temp=scratch/dst.name
        bundled=app/('Frameworks' if 'archive' in meta else 'Resources/English')/dst.name
        if verify(bundled,meta.get('signed',meta['sha256'])):
            shutil.copy2(bundled,temp)
        elif 'archive' in meta:
            if not wheel.exists():fetch(wheel,spec['wheel'])
            with zipfile.ZipFile(wheel) as z:temp.write_bytes(z.read(meta['archive']))
            if not verify(temp,meta['sha256']): raise SystemExit('Unexpected native speech library.')
            temp.chmod(0o755)
        else:fetch(temp,meta)
        dst.parent.mkdir(parents=True,exist_ok=True)
        temp.rename(dst)
print('Verified Moonshine English Medium and ONNX Runtime for Apple silicon.')
