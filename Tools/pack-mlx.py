"""Package the relocatable inference interpreter, never the user's model cache."""
from pathlib import Path
import base64, csv, hashlib, os, shutil, subprocess, sys, tarfile, tempfile

if sys.version_info[:2] != (3,12) or sys.prefix==sys.base_prefix:
    sys.exit('Use the standalone Python 3.12 inference environment.')
base=Path(sys.base_prefix)
lib=Path('lib/python3.12')
site=lib/'site-packages'
out=Path('build/mlx-runtime.tar.xz')


def record_hash(path):
    raw=hashlib.sha256(path.read_bytes()).digest()
    return 'sha256='+base64.urlsafe_b64encode(raw).decode().rstrip('=')


def signed_extension(stage):
    """The protobuf universal wheel can ship a partially signed extension.
    Check its wheel record, then sign a separate copy and revise only the
    archive's RECORD. Never alter the source environment or a valid signature.
    """
    installed=Path(sys.prefix)/site
    relative=Path('google/_upb/_message.abi3.so')
    original=installed/relative
    if not original.exists():return {}
    check=['/usr/bin/codesign','--verify','--strict']
    if subprocess.run([*check,original],capture_output=True).returncode==0:return {}
    records=list(installed.glob('protobuf-*.dist-info/RECORD'))
    if original.is_symlink() or len(records)!=1 or records[0].is_symlink():
        sys.exit('Unexpected protobuf installation. Reinstall the inference environment.')
    record=records[0]
    with record.open(newline='') as f:
        rows=list(csv.reader(f))
    matches=[row for row in rows if row and row[0]==str(relative)]
    if len(matches)!=1 or matches[0][1:]!=[record_hash(original),str(original.stat().st_size)]:
        sys.exit('The protobuf extension differs from its installed wheel record.')
    target=stage/original.name
    shutil.copyfile(original,target)
    target.chmod(0o755)
    subprocess.run(['/usr/bin/codesign','--force','--sign','-',target],check=True)
    subprocess.run([*check,target],check=True)
    matches[0][1:]=[record_hash(target),str(target.stat().st_size)]
    updated=stage/record.name
    with updated.open('w',newline='') as f:
        csv.writer(f).writerows(rows)
    return {str(site/relative):target,str(record.relative_to(sys.prefix)):updated}


def metadata(item):
    if not (item.isfile() or item.isdir()):return None
    item.uid=item.gid=0
    item.uname=item.gname=''
    return item


def filtered(item):
    if '__pycache__' in item.name or item.name.endswith(('.pyc','.pyo')): return None
    if item.name==str(site) or item.name.endswith('/direct_url.json'): return None
    # The headless interpreter has no Tcl/Tk libraries.
    if item.name==str(lib/'tkinter') or item.name.startswith(str(lib/'lib-dynload/_tkinter.')):return None
    if item.name in replacements:return None
    return metadata(item)


with tempfile.TemporaryDirectory(dir=out.parent,prefix='mlx-package-') as folder:
    stage=Path(folder)
    temp=stage/out.name
    replacements=signed_extension(stage)
    with tarfile.open(temp,'w:xz',preset=3) as tar:
        for path in (Path('bin/python3.12'),lib):
            tar.add(base/path,str(path),filter=filtered)
        for path in sorted((Path(sys.prefix)/site).iterdir()):
            if path.name.startswith(('.', 'pip','soup_cli','plotext','hf_xet','kernels')): continue
            tar.add(path,str(site/path.name),filter=filtered)
        for name,replacement in replacements.items():
            tar.add(replacement,name,filter=metadata)
    os.replace(temp,out)
print('Offline MLX archive',out.stat().st_size,'bytes')
