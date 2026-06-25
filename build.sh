#!/usr/bin/env bash
#
# Build SpokenAudioFix.dylib for arm64 iOS without Xcode.
# Works on Linux (clang + lld) or macOS. No Theos required.
#
# Usage:
#   ./build.sh                 # auto-downloads an iOS SDK if needed, builds release
#   SAF_DEBUG=1 ./build.sh     # build with NSLog tracing (tag "SAFIX")
#   SDK=/path/to/iPhoneOSXX.sdk ./build.sh   # use your own SDK
#
set -euo pipefail
cd "$(dirname "$0")"

OUT="${OUT:-build/SpokenAudioFix.dylib}"
MINOS="${MINOS:-14.0}"
SAF_DEBUG="${SAF_DEBUG:-0}"
mkdir -p "$(dirname "$OUT")"

# --- locate or fetch an iOS SDK (with .tbd stubs) -----------------------------
if [[ -z "${SDK:-}" ]]; then
  SDK="$(ls -d sdk/iPhoneOS*.sdk 2>/dev/null | head -1 || true)"
fi
if [[ -z "${SDK:-}" || ! -d "$SDK" ]]; then
  echo "[*] No SDK found; downloading a lean iOS 13.2 SDK (sufficient for all APIs used)…"
  mkdir -p sdk && pushd sdk >/dev/null
  curl -sSL -o repo.tgz "https://codeload.github.com/okanon/iPhoneOS.sdk/tar.gz/refs/heads/master"
  tar -xzf repo.tgz --wildcards 'iPhoneOS.sdk-master/iPhoneOS13.2.sdk/*'
  mv iPhoneOS.sdk-master/iPhoneOS13.2.sdk ./iPhoneOS13.2.sdk
  rm -rf repo.tgz iPhoneOS.sdk-master
  popd >/dev/null
  SDK="sdk/iPhoneOS13.2.sdk"
fi
echo "[*] SDK: $SDK"

# --- pick a Mach-O linker -----------------------------------------------------
LD=""
if command -v ld64.lld >/dev/null 2>&1; then LD="$(command -v ld64.lld)"
elif command -v ld64.lld-18 >/dev/null 2>&1; then LD="$(command -v ld64.lld-18)"
elif command -v lld >/dev/null 2>&1; then
  # expose lld's mach-o flavor as ld64.lld (lld dispatches on argv[0])
  ln -sf "$(command -v lld)" "$(dirname "$(command -v lld)")/ld64.lld" 2>/dev/null || true
  LD="ld64.lld"
fi

DEFS=()
[[ "$SAF_DEBUG" == "1" ]] && DEFS+=(-DSAF_DEBUG=1) && echo "[*] DEBUG logging enabled"

echo "[*] compiling $OUT"
if [[ "$(uname)" == "Darwin" ]]; then
  # macOS: native toolchain, no SDK download needed (xcrun finds it)
  xcrun -sdk iphoneos clang \
    -arch arm64 -mios-version-min="$MINOS" -fobjc-arc -fblocks \
    -Wno-deprecated-declarations -Wno-unused -dynamiclib \
    -install_name @executable_path/Frameworks/SpokenAudioFix.dylib \
    -framework Foundation -framework UIKit -framework AVFoundation -framework QuartzCore -framework CoreGraphics \
    "${DEFS[@]}" -o "$OUT" Sources/SpokenAudioFix.m
else
  clang \
    -target arm64-apple-ios"$MINOS" -isysroot "$SDK" -fobjc-arc -fblocks \
    -Wno-deprecated-declarations -Wno-unused -dynamiclib \
    -install_name @executable_path/Frameworks/SpokenAudioFix.dylib \
    -framework Foundation -framework UIKit -framework AVFoundation -framework QuartzCore -framework CoreGraphics \
    -fuse-ld="$LD" -Wl,-arch,arm64 -Wl,-platform_version,ios,"$MINOS",13.2 -Wl,-syslibroot,"$SDK" \
    "${DEFS[@]}" -o "$OUT" Sources/SpokenAudioFix.m
fi
echo "[*] done -> $OUT"
file "$OUT"
