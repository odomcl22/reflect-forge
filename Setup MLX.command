#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
parent="$(dirname "$PWD")"
venv="$parent/.reflect-runtime"
if [[ "$(uname -m)" != arm64 ]]; then echo "MLX needs an Apple silicon Mac."; exit 1; fi
case "${1:-}" in
    ""|--check|--sample) ;;
    *) echo "Use --check to verify your environment or --sample to include the Qwen download."; exit 2 ;;
esac
if [[ "$(sw_vers -productVersion | cut -d. -f1)" -lt 15 ]]; then echo "This MLX package requires macOS 15 or later."; exit 1; fi
export PIP_DISABLE_PIP_VERSION_CHECK=1
if [[ ! -x "$venv/bin/python" ]]; then
    if [[ "${1:-}" == "--check" ]]; then echo "No environment at $venv. Run Setup MLX.command first."; exit 1; fi
    candidate="${REFLECT_PYTHON:-}"
    if [[ -z "$candidate" ]]; then
        for version in python3.12 python3.13 python3.11 python3; do
            if command -v "$version" >/dev/null && "$version" -I -c 'import sys;sys.exit(not ((3,11)<=sys.version_info[:2]<=(3,13)))'; then
                candidate="$(command -v "$version")"; break
            fi
        done
    fi
    if [[ -z "$candidate" ]]; then echo "Install Python 3.12 for Apple silicon or set REFLECT_PYTHON to a supported Python executable.";exit 1;fi
    "$candidate" -m venv "$venv"
fi
if [[ "${1:-}" != "--check" ]]; then
    "$venv/bin/python" -m pip install --only-binary=:all: 'soup-cli[mlx]==0.78.1' 'mlx==0.32.5' 'mlx-lm==0.32.2'
fi
"$venv/bin/python" -m pip --no-cache-dir check
"$venv/bin/python" -I -c 'import importlib.metadata as md; print({n:md.version(n) for n in ("soup-cli","mlx","mlx-lm")})'
if [[ "${1:-}" != "--check" ]]; then mkdir -p "$parent/Reflect Training Runs" "$parent/Reflect Models"; fi
if [[ "${1:-}" == "--sample" ]]; then "$venv/bin/python" -I -B Tools/sample-model.py; fi
echo "Python  $venv/bin/python"
echo "Soup    $venv/bin/soup"
echo "Open Reflect Forge and select Models → MLX. Browse to a local model folder."
