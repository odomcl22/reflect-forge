#!/bin/bash
set -euo pipefail
target="$1/Contents"
kit="${BONSAI_ROOT:-$PWD/../Bonsai-2.5}"
fw="$target/Frameworks"
mkdir -p "$target/Helpers" "$target/Resources/Notices" "$fw"
# The chat parser exposes a C++ ABI. Use matching, pinned headers and
# binaries from the local arm64 kit (ggml-org/llama.cpp build 13304).
(
  export LC_ALL=C
  dist="${FORGE_LLAMA_KIT:-$kit/v12/q4}"
  work=$(mktemp -d "${TMPDIR:-/tmp}/forge-llama.XXXXXXXX")
  trap 'rm -rf "$work"' EXIT
  src="llama.cpp-2dbf557c41a1969a54e1118c9db61c1617ad84b1"
  python3 -IB - "$dist" <<'VERIFY'
import hashlib, pathlib, sys
for name, digest in [
    ("official.tar.gz", "6c4d5ed3789979c6fc1849fea865f81e1bb3cc076eda7c2dfeb5b8a00e27f769"),
    ("official-source.tar.gz", "d2a7d6a71899190d6c3dd861fdc1d7dda8c947f36e80cc40efde5dd51103d431"),
]:
    path = pathlib.Path(sys.argv[1], name)
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    if h.hexdigest() != digest:
        sys.exit(f"Incorrect llama.cpp b13304 archive: {path}")
VERIFY
  tar -xzf "$dist/official-source.tar.gz" -C "$work" "$src/common" "$src/include" "$src/ggml/include"
  tar -xzf "$dist/official.tar.gz" -C "$work" llama-b13304/LICENSE 'llama-b13304/lib*.dylib'
  bin="$work/llama-b13304"
  cp "$bin/LICENSE" "$target/Resources/Notices/llama.cpp.txt"
  for lib in llama llama-common ggml ggml-{base,cpu,blas,metal,rpc}; do
    cp -L "$bin/lib$lib.1.dylib" "$fw/"
  done
  clang++ -std=c++17 -O2 -fobjc-arc -framework Foundation \
    -I"$work/$src/common" -I"$work/$src/include" -I"$work/$src/ggml/include" \
    Runtime/LocalGGUF.mm -L"$bin" -lllama-common -lllama \
    -Wl,-rpath,@executable_path/../Frameworks -o "$target/Helpers/LocalGGUF"
  # Remove only the former embedded worker ABI if rebuilding over a 0.9.13 bundle.
  rm -f "$fw"/lib{llama,ggml,ggml-base,ggml-cpu,ggml-blas,ggml-metal,ggml-rpc}.0.dylib
)
# P210 uses a different llama ABI. Preserve its private loader paths.
b="$target/Resources/Bonsai"
mkdir -p "$b/v17/lib"
cp "$kit/v17/lib/"*.0.dylib "$b/v17/lib/"
for v in v17 v18 v19 v20 v21 v22; do
  mkdir -p "$b/$v/bin"
  if [[ "$v" == v22 && ! -x "$kit/$v/bin/text" ]]; then
    # Older development kits still build without the optional V22 client.
    if [[ -f "$b/v22/bin/text" ]]; then unlink "$b/v22/bin/text"; fi
    continue
  fi
  cp "$kit/$v/bin/text" "$b/$v/bin/"
done
# Adds phase counters to the app copy only. Kits containing just the
# executables retain their original text client and report wall time only.
for v in v21 v22; do
  if [[ -x "$b/$v/bin/text" ]]; then python3 -IB Tools/v21-timing.py "$kit" "$b/$v/bin/text" "$v"; fi
done
for exe in "$target/Helpers/LocalGGUF" "$b"/v*/bin/text "$b"/v17/lib/*.dylib; do
  codesign --force --sign - "$exe"
done
if [[ ! -f build/mlx-runtime.tar.xz || Tools/pack-mlx.py -nt build/mlx-runtime.tar.xz ]]; then
  ../.reflect-runtime/bin/python -IB Tools/pack-mlx.py
fi
cp build/mlx-runtime.tar.xz "$target/Resources/"
