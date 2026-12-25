"""Make separate reviewable source and Mac archives. Run after build.command."""
import hashlib
import plistlib
import re
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'build' / 'Reflect Forge.app'
VERSION = plistlib.loads((ROOT / 'Info.plist').read_bytes())['CFBundleShortVersionString']
PUBLIC = ('Examples', 'Runtime', 'Sources', 'Tests', 'Tools', 'UI', 'Voice/Notices', 'ThirdParty')
FILES = ('Voice/manifest.json', 'Info.plist', 'Reflect.icns', '.gitignore',
         'MLX-page.txt', 'MLX-steps.txt', 'Setup MLX.command', 'Setup Voice.command',
         'Test Reflect Forge.command', 'build.command', 'test.command')
SCREENSHOTS = ('Abilities','AgentFlows','BonsaiModels','Clarify','ComputerStart','ComputerUse','Connections','Continued',
               'Dictation','ExtendedNodes','FlowLibrary','GameNodes','LinkedSkill','MultiStep',
               'Paused','PracticeAgent','Preview','Review','TestNode','Training','Transcript','VoiceModels')
BAD_EXT = {'.pyc','.b17','.b18','.b19','.gguf','.safetensors','.pem','.key','.wav','.aiff','.zip'}

def files(directory):
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError(directory)
    for item in sorted(directory.iterdir()):
        if item.is_symlink():
            raise ValueError(item)
        if item.name in ('.DS_Store','__pycache__') or item.name.startswith('._'):
            continue
        if item.is_dir():
            yield from files(item)
        else:
            yield item

def sources():
    for folder in PUBLIC:
        yield from files(ROOT / folder)
    yield from (ROOT / name for name in FILES)
    yield from (ROOT / (name+'.png') for name in SCREENSHOTS)
    yield from sorted(ROOT.glob('*.md'))

def archive(kind, items):
    dest = ROOT.parent / ('Reflect-Forge-'+VERSION+'-'+kind+'.zip')
    with tempfile.TemporaryDirectory(dir=ROOT / 'build') as scratch:
        pending = Path(scratch)/dest.name
        with ZipFile(pending,'w',compression=ZIP_DEFLATED,compresslevel=4) as bundle:
            for item in items:
                if item.is_symlink() or not item.is_file() or item.suffix.lower() in BAD_EXT:
                    raise ValueError(item)
                rel=item.relative_to(ROOT)
                if 'work' in rel.parts or '.git' in rel.parts or item.name.startswith('.env'):
                    raise ValueError(item)
                if kind=='Source' and (item.stat().st_size>5_000_000 or 'build' in rel.parts):
                    raise ValueError(item)
                bundle.write(item, Path('Reflect Forge') / rel)
        with ZipFile(pending) as bundle:
            bad=bundle.testzip()
            if bad is not None or len(set(bundle.namelist())) != len(bundle.namelist()):
                raise ValueError(bad or 'Duplicate path')
        digest=hashlib.sha256()
        with pending.open('rb') as stream:
            for block in iter(lambda:stream.read(1048576),b''):
                digest.update(block)
        pending.replace(dest)
    dest.with_suffix('.zip.sha256').write_text(digest.hexdigest()+'  '+dest.name+'\n')
    print(dest.name, len(items), 'files verified',flush=True)

def main():
    if not re.fullmatch(r'\d+\.\d+\.\d+',VERSION):
        raise ValueError('Check version')
    if (APP/'Contents/Info.plist').read_bytes() != (ROOT/'Info.plist').read_bytes():
        raise ValueError('Rebuild the Mac application first')
    subprocess.run(['/usr/bin/codesign','--verify','--strict','--deep',str(APP)],check=True)
    subprocess.run(['/usr/bin/diff','-qr',str(ROOT/'UI'),str(APP/'Contents/Resources/UI')],check=True)
    public=list(sources())
    archive('Source',public)
    archive('Mac',public+list(files(APP)))

if __name__=='__main__':
    main()
