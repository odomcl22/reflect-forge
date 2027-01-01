#!/bin/bash
# Source distribution. The default build uses a separately configured model.
set -euo pipefail
cd "$(dirname "$0")"
voice=0
engines=0
name='Reflect Forge'
for option in "$@"; do
  case "$option" in
    --dev) name='Reflect Forge Dev' ;;
    --voice) voice=1 ;;
    --engines) engines=1 ;;
    *) echo "Usage: ./build.command [--dev] [--voice] [--engines]" >&2; exit 2 ;;
  esac
done
if [[ "$(uname -m)" != arm64 || "$(sw_vers -productVersion | cut -d. -f1)" -lt 15 ]]; then
  echo "Build on Apple silicon with macOS 15 or newer." >&2
  exit 1
fi
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
mkdir -p "$CLANG_MODULE_CACHE_PATH"
stage=$(mktemp -d "$PWD/build/forge.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
target="$stage/$name.app"
contents="$target/Contents"
res="$contents/Resources"
mkdir -p "$contents/MacOS" "$res/UI" "$res/Notices" "$contents/Helpers" "$contents/Frameworks"
/usr/bin/swiftc -swift-version 5 -whole-module-optimization -Onone -target arm64-apple-macosx15.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" -D RELEASE Sources/*.swift -o "$contents/MacOS/Reflect Forge"
/usr/bin/swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" Tools/Icon.swift
/usr/bin/python3 -IB Tools/pack-icon.py
cp Reflect.icns Examples/sample-training.jsonl Runtime/*.js Runtime/*.py "$res/"
cp UI/* "$res/UI/"
cp ThirdParty/Freefall-LICENSE.txt "$res/Notices/"
cp Info.plist "$contents/"
if (( voice )); then
  ./"Setup Voice.command" --check
  mkdir -p "$res/English"
  /usr/bin/swiftc -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" -import-objc-header Runtime/VoiceAPI.h -L "$PWD/Voice/Libraries" -lmoonshine -Xlinker -rpath -Xlinker @executable_path/../Frameworks Runtime/VoiceHelper.swift -o "$contents/Helpers/ReflectVoice"
  cp Voice/Libraries/*.dylib "$contents/Frameworks/"
  for item in "$contents/Frameworks/"*.dylib "$contents/Helpers/ReflectVoice"; do
    /usr/bin/codesign --force --sign - "$item"
  done
  cp Voice/English/* "$res/English/"
  cp Voice/Notices/* "$res/Notices/"
fi
if (( engines )); then bash Tools/engines.sh "$target"; fi
/usr/bin/plutil -lint "$contents/Info.plist"
/usr/bin/codesign --force --sign - "$target"
/usr/bin/codesign --verify --strict --deep "$target"
dest="$PWD/build/$name.app"
if [[ -e "$dest" || -L "$dest" ]]; then
  [[ ! -L "$dest" && "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == dev.reflect.forge ]] || exit 1
  mv "$dest" "$stage/old.app"
fi
if ! mv "$target" "$dest"; then
  if [[ -e "$stage/old.app" ]]; then mv "$stage/old.app" "$dest" || { trap - EXIT; echo "Earlier build kept in $stage"; }; fi
  exit 1
fi
echo "Built $dest"
