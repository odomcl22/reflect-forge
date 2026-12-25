"""Opt-in sample for a new Mac. Only load the pinned model files after verifying their hashes."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile

here = Path(__file__).resolve().parent
spec = json.loads((here / 'sample-model.json').read_text())
models = here.parents[1] / 'Reflect Models'
target = models / spec['repo'].split('/')[-1]


def verify(directory):
    for name, expected in spec['files'].items():
        path = directory / name
        if not path.is_file() or path.is_symlink():
            sys.exit(f'Missing local model file or unexpected link at {path}.')
        with path.open('rb') as stream:
            if hashlib.file_digest(stream, 'sha256').hexdigest() != expected:
                sys.exit(f'Unexpected checksum for {path}. Existing model files will stay in place.')


if target.exists():
    verify(target)
elif '--check' in sys.argv:
    sys.exit(f'Sample model unavailable at {target}.')
else:
    from huggingface_hub import snapshot_download
    models.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=models) as temp:
        staging = Path(temp) / 'weights'
        snapshot_download(repo_id=spec['repo'], revision=spec['revision'], local_dir=staging,
                          token=False, allow_patterns=list(spec['files']))
        verify(staging)
        if target.exists():
            sys.exit('Model folder already exists. Check it manually.')
        staging.rename(target)
print('Verified sample model', target)
