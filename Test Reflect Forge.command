#!/bin/bash
# Standalone local acceptance check. The temporary app uses a generated sentence
# in place of a microphone. Only the developer's small optional MLX model is used.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p build
report="$PWD/build/Reflect Forge test results.txt"
app="$PWD/build/Reflect Forge.app"
parent="$(dirname "$PWD")"
function reflect_result() {
  printf '%s\n' "$1" | tee -a "$report"
}
function reflect_exit() {
    code=$?
    if [[ $code != 0 ]]; then
        reflect_result "CHECK FAILED. Read the last result above and the test log in the build folder."
    fi
    echo "Report saved in $report"
    if [[ -t 0 && -t 1 ]]; then read -r -p "Press Return to close." || true; fi
}
trap reflect_exit EXIT
printf 'Reflect Forge desktop check %s\n' "$(date '+%Y-%m-%d %H:%M')" > "$report"
echo "Reflect Forge will check its signature, voice input, agent workflow and review controls."
echo "A separate test window will appear and close on its own. No microphone access is needed."
/usr/bin/codesign --verify --strict --deep "$app"
diff -qr UI "$app/Contents/Resources/UI"
cmp Runtime/mlx_worker.py "$app/Contents/Resources/mlx_worker.py"
reflect_result "PASS  App signature and bundled interface"
echo "Building a temporary test window with Apple developer tools…"
./build.command --qa > build/desktop-build.log 2>&1 || { tail -20 build/desktop-build.log; exit 1; }
text=$("$app/Contents/Helpers/ReflectVoice" "$app/Contents/Resources/English" "$PWD/build/SpeechTest.wav")
echo "$text" | grep -qi 'Open Reflect Forge'
echo "$text" | grep -qi 'do not edit any files'
reflect_result "PASS  Speech decoder in the release app heard “$text”"
"./build/ForgeQA.app/Contents/MacOS/Reflect Forge" > build/desktop-check.log 2>&1 || { tail -20 build/desktop-check.log; exit 1; }
grep -q '^PASS Planner' build/desktop-check.log
grep -q '^PASS: desktop bridge' build/desktop-check.log
grep -q '^PASS Local speech' build/desktop-check.log
grep '^PASS' build/desktop-check.log | tee -a "$report"
python="$parent/.reflect-runtime/bin/python"
model="$parent/Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit"
if [[ -x "$python" && -f "$model/config.json" && -f "$model/model.safetensors" ]]; then
    echo "Testing the sample MLX model with two fixed questions…"
    ./test.command --mlx "$python" "$model" | tee -a "$report"
    reflect_result "PASS  Reflect Forge desktop and the local model passed."
else
    reflect_result "PASS  Reflect Forge desktop passed. MLX was skipped because the optional sample is absent."
fi
echo "To test your physical mic, open Reflect Forge and press Shift–Command–D."
