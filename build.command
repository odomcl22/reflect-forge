#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
target="$PWD/build/Reflect Forge.app"
extra=(-D RELEASE)
if [[ "${1:-}" == "--game-qa" ]]; then
  target="$PWD/build/GameWindowQA.app"
  extra=(-D QA Tests/GameWindowQA.swift)
elif [[ "${1:-}" == "--qa" ]]; then
  target="$PWD/build/ForgeQA.app"
  extra=(-D QA Tests/WindowQA.swift)
fi
export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/ReflectModules"
./"Setup Voice.command" --offline
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources/UI" "$CLANG_MODULE_CACHE_PATH"
swiftc -swift-version 5 -whole-module-optimization -Onone -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/*.swift "${extra[@]}" -o "$target/Contents/MacOS/Reflect Forge"
helper="$target/Contents/Helpers/ReflectVoice"
mkdir -p "$target/Contents/Frameworks" "$target/Contents/Helpers" "$target/Contents/Resources/English" "$target/Contents/Resources/Notices"
swiftc -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" -import-objc-header Runtime/VoiceAPI.h -L "$PWD/Voice/Libraries" -lmoonshine -Xlinker -rpath -Xlinker @executable_path/../Frameworks Runtime/VoiceHelper.swift -o "$helper"
cp Voice/Libraries/*.dylib "$target/Contents/Frameworks/"
for library in "$target"/Contents/Frameworks/*.dylib "$helper"; do
  /usr/bin/codesign --force --sign - "$library"
done
cp Voice/English/* "$target/Contents/Resources/English/"
cp Voice/Notices/* "$target/Contents/Resources/Notices/"
cp ThirdParty/Freefall-LICENSE.txt "$target/Contents/Resources/Notices/"
cp Runtime/mlx_worker.py Runtime/parakeet.py Examples/sample-training.jsonl "$target/Contents/Resources/"
cp Info.plist "$target/Contents/"
cp UI/* "$target/Contents/Resources/UI/"
cp Reflect.icns "$target/Contents/Resources/"
if [[ "${1:-}" == "--qa" ]]; then
  /usr/bin/say -v Samantha -o build/SpeechTest.aiff "Open Reflect Forge and run the tests. Do not edit any files."
  /usr/bin/afconvert -f WAVE -d LEI16@16000 -c 1 build/SpeechTest.aiff build/SpeechTest.wav
  plutil -replace CFBundleIdentifier -string dev.reflect.forge.windowqa "$target/Contents/Info.plist"
elif [[ "${1:-}" == "--game-qa" ]]; then
  plutil -replace CFBundleIdentifier -string dev.reflect.forge.gameqa "$target/Contents/Info.plist"
fi
plutil -lint "$target/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$target"
/usr/bin/codesign --verify --strict --deep "$target"
echo "$target"
