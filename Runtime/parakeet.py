"""Pinned installer and offline dictation worker for Reflect Forge.

NVIDIA Parakeet TDT 0.6B v3 (CC BY 4.0) exported to INT8 ONNX by csukuangfj.
Activated only by a local user gesture. The decoder makes no network calls.
"""
import array
import hashlib
import os
from pathlib import Path
import platform
import shutil
import sys
import wave

MODEL = "csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8"
REVISION = "1b9656b62082e659d631466eedad15e7fa75b2e0"
VERSION = "2.0.4"
WEIGHTS = {
    "tokens.txt": (93939, "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"),
    "decoder.int8.onnx": (11845274, "0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5"),
    "joiner.int8.onnx": (6355277, "cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98"),
    "encoder.int8.onnx": (653312901, "75746d7d8c3c386eb12e4a853f97bc821c577f2635aba078777ed3466c5dfd2f"),
}
# File sizes and SHA-256 digests from the official PyPI project releases.
WHEELS = {
    "core": (10553817, "e5ee190b0ec1ffb00b8bacb1b4b3aed1ad6ae4d4d16b9a4f245244cfe9c18e4a"),
    "cp39": (2845837, "a180d0756a343809ac186a0621c73ede60f0eab8dc33a79032297d5e54c22733"),
    "cp310": (2845663, "a25956bc6b922a8a1e9d4a4efb257af173eadbc53640a2fdd782df4c826724f0"),
    "cp311": (2848029, "4b6715f0e7ba7af53173d58437d3168ce2d46db15d7b2a06597829f10df1a07b"),
    "cp312": (2855914, "78749e5e696ab34ba624890faa74c675f5d665aab4c74cc9f0edd0d17d8185f4"),
    "cp313": (2856194, "64f2aec8f62cc26ce3c70575325e87fe1ecbfc17d83ba07c3eaa426b7364e812"),
    "cp314": (2858796, "f3dec490de335c4d6003f3d9891339577147338c693d63d2854d4304f0bf9b77"),
    "cp315": (2858611, "52953a1e25a34b4e3d42f0502c5c001bfc3b135923d2c14d99846dfdea22fef6"),
}
ABI = "cp%d%d" % sys.version_info[:2]
RATE = 16000


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_files(root):
    for name, (size, digest) in WEIGHTS.items():
        path = root / name
        require(path.is_file() and not path.is_symlink() and path.stat().st_size == size,
                "The Parakeet installation is incomplete. Reinstall from Abilities.")
        h = hashlib.sha256()
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                h.update(chunk)
        require(h.hexdigest() == digest, "Parakeet file verification failed.")


def fetch(url, path, spec, update):
    from urllib.request import urlopen, Request
    expected, digest = spec
    h = hashlib.sha256()
    received = 0
    with urlopen(Request(url, headers={"User-Agent": "Reflect-Forge/Parakeet"}), timeout=90) as response:
        require(response.status == 200 and response.url.startswith("https://"), "Incomplete model download.")
        with path.open("xb") as target:
            while True:
                chunk = response.read(1024 * 1024)
                if not chunk:
                    break
                received += len(chunk)
                require(received <= expected, "Unexpected model download size.")
                h.update(chunk)
                target.write(chunk)
                update(received)
    require(received == expected and h.hexdigest() == digest, "Download verification failed for " + path.name)


def wheel_url(tag):
    import json
    from urllib.request import urlopen
    project = "sherpa-onnx-core" if tag == "core" else "sherpa-onnx"
    abi = "py3-none" if tag == "core" else tag + "-" + tag
    filename = f"{project.replace('-', '_')}-{VERSION}-{abi}-macosx_11_0_arm64.whl"
    with urlopen(f"https://pypi.org/pypi/{project}/{VERSION}/json", timeout=30) as response:
        records = json.loads(response.read(2_000_000))["urls"]
    for item in records:
        if (item["filename"] == filename and
                item["url"].startswith("https://files.pythonhosted.org/packages/") and
                item["digests"]["sha256"] == WHEELS[tag][1]):
            return item["url"]
    raise ValueError("Pinned sherpa-onnx wheel is unavailable.")


def unpack(path, site):
    from zipfile import ZipFile
    with ZipFile(path) as archive:
        for member in archive.infolist():
            relative = Path(member.filename)
            # Both verified wheels are pure package trees. No installer hooks,
            # console entry points or .pth files are needed for recognition.
            require(not relative.is_absolute() and ".." not in relative.parts, "Unsafe wheel path.")
            if (member.is_dir() or
                    (relative.parts[0] != "sherpa_onnx" and not relative.parts[0].endswith(".dist-info"))):
                continue
            target = site / relative
            target.parent.mkdir(exist_ok=True, parents=True)
            with archive.open(member) as src, target.open("xb") as dst:
                shutil.copyfileobj(src, dst)


def install(folder):
    import venv
    import subprocess
    require(platform.machine() == "arm64" and sys.platform == "darwin" and ABI in WHEELS,
            "Use native Apple silicon Python 3.9 through 3.15.")
    require(folder.is_dir() and not folder.is_symlink() and not list(folder.iterdir()),
            "Use a fresh, empty installation folder.")
    require(shutil.disk_usage(folder).free >= 1_000_000_000, "Free at least 1 GB for Parakeet.")
    total = sum(size for size, _ in WEIGHTS.values()) + WHEELS[ABI][0] + WHEELS["core"][0]
    finished = 0
    previous = ""

    def progress(text):
        nonlocal previous
        if text != previous:
            (folder / "progress").write_text(text, encoding="utf8")
            print(text, flush=True)
            previous = text

    def update(received):
        progress("Downloading Parakeet · %d of %d MB" % ((finished + received) // 1_000_000, total // 1_000_000))

    progress("Preparing a private voice environment…")
    env = folder / "engine"
    venv.EnvBuilder(with_pip=False, symlinks=True).create(env)
    site = env / "lib" / ("python%d.%d" % sys.version_info[:2]) / "site-packages"
    site.mkdir(parents=True, exist_ok=True)
    for tag in ("core", ABI):
        archive = folder / (tag + ".whl")
        fetch(wheel_url(tag), archive, WHEELS[tag], update)
        unpack(archive, site)
        archive.unlink()
        finished += WHEELS[tag][0]
    python = env / "bin" / "python3"
    # Load the verified native package before fetching the much larger weights.
    subprocess.run([str(python), "-I", "-B", "-c",
                    "from sherpa_onnx import OfflineRecognizer; assert OfflineRecognizer.from_transducer"],
                   check=True, timeout=60, stdin=subprocess.DEVNULL)
    for name, spec in WEIGHTS.items():
        fetch(f"https://huggingface.co/{MODEL}/resolve/{REVISION}/{name}", folder / name, spec, update)
        finished += spec[0]
    progress("Verifying local model files…")
    check_files(folder)
    (folder / "NOTICE.txt").write_text(
        "NVIDIA Parakeet TDT 0.6B v3. CC BY 4.0. INT8 ONNX export by csukuangfj.\n"
        "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3\n"
        f"https://huggingface.co/{MODEL}/tree/{REVISION}\n"
        "https://creativecommons.org/licenses/by/4.0/\n"
        "sherpa-onnx 2.0.4, https://github.com/k2-fsa/sherpa-onnx\n", encoding="utf8")
    (folder / "ready").write_text(f"{REVISION} {VERSION}\n")
    progress("Parakeet is ready.")


def segments(samples):
    # Keep attention memory bounded. Prefer quiet 60 ms gaps near each cut.
    start = 0
    while len(samples) - start > 28 * RATE:
        candidates = range(start + 23 * RATE, start + 27 * RATE, RATE // 50)
        end = min(candidates, key=lambda i: sum(abs(s) for s in samples[i-480:i+480:4]))
        yield samples[start:end]
        start = end
    if start < len(samples):
        yield samples[start:]


def read_recording(path):
    with wave.open(str(path), "rb") as clip:
        require(clip.getframerate() == RATE and clip.getnchannels() == 1 and clip.getsampwidth() == 2,
                "Expected mono 16 kHz PCM16 WAV.")
        require(RATE // 5 <= clip.getnframes() <= 121 * RATE, "Unsupported clip duration.")
        samples = array.array("h", clip.readframes(clip.getnframes()))
        require(len(samples) == clip.getnframes(), "Truncated audio.")
    return samples


def transcribe(folder, path):
    samples = read_recording(path)
    require((folder / "ready").read_text().strip() == f"{REVISION} {VERSION}", "Reinstall Parakeet.")
    check_files(folder)
    import sherpa_onnx
    recognizer = sherpa_onnx.OfflineRecognizer.from_transducer(
        encoder=str(folder / "encoder.int8.onnx"), decoder=str(folder / "decoder.int8.onnx"),
        joiner=str(folder / "joiner.int8.onnx"), tokens=str(folder / "tokens.txt"),
        num_threads=2, sample_rate=RATE, feature_dim=128, model_type="nemo_transducer", provider="cpu")
    result = []
    for part in segments(samples):
        if sum(1 for s in part if abs(s) > 32) < 160:
            continue
        stream = recognizer.create_stream()
        stream.accept_waveform(RATE, [s / 32768.0 for s in part])
        recognizer.decode_stream(stream)
        text = stream.result.text.strip()
        if text:
            result.append(text)
    sys.stdout.buffer.write(" ".join(result).encode("utf8"))


def main(args):
    os.umask(0o077)
    if len(args) == 2 and args[0] == "install":
        install(Path(args[1]))
    elif len(args) == 3 and args[0] == "transcribe":
        transcribe(Path(args[1]), Path(args[2]))
    elif len(args) == 2 and args[0] == "verify":
        check_files(Path(args[1]))
    else:
        raise ValueError("Invalid Parakeet operation.")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except ValueError as exc:
        sys.exit(str(exc)[:200])
    except Exception as exc:
        # Never expose recording paths or temporary signed download URLs.
        sys.exit("Parakeet operation failed (" + type(exc).__name__ + "). Check the connection, disk space and Python installation.")
