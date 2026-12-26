#!/bin/bash
# Builds the unsigned IPA (RealAI.ipa). First with llama.cpp (Gemma chat); if that
# fails, without it (sentence AI only), so there is always an IPA.
set -u
cd "$(dirname "$0")/.."

build() {  # $1 = spec, $2 = log
  rm -rf build RealAI.xcodeproj
  sleep 2
  xcodegen generate --spec "$1" || return 1
  xcodebuild -project RealAI.xcodeproj -scheme RealAI -configuration Release -sdk iphoneos \
    -destination 'generic/platform=iOS' -derivedDataPath build \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > "$2" 2>&1
  local rc=$?
  tail -n 20 "$2"
  if [ $rc -ne 0 ]; then echo "---- errors ($2) ----"; grep -E "error:" "$2" | sort -u | head -40; fi
  return $rc
}

MODE="mit Sprachmodell"
if bash tools/build_llama.sh > build-llama.log 2>&1; then
  tail -n 5 build-llama.log
  if ! build project.yml build-app.log; then
    echo "::warning::App build with llama.cpp failed - building without it"
    MODE="ohne Sprachmodell"
  fi
else
  echo "::warning::llama.cpp build for iOS 12 failed - building without it"
  grep -E "error|Error" build-llama.log | head -40
  MODE="ohne Sprachmodell"
fi
if [ "$MODE" = "ohne Sprachmodell" ]; then
  sed '/# LLAMA/d' project.yml > project-nollm.yml
  build project-nollm.yml build-fallback.log || { echo "::error::Build failed"; exit 1; }
fi

BIN=build/Build/Products/Release-iphoneos/RealAI.app/RealAI
echo "---- iOS 12 check ----"
otool -l "$BIN" | grep -A4 -E "LC_VERSION_MIN_IPHONEOS|LC_BUILD_VERSION" | grep -E "version|minos" | head -2
if nm -um "$BIN" | grep -E "__fs10filesystem|filesystem_error"; then
  echo "::error::App binary still uses std::filesystem (iOS 13+) - it would crash on iOS 12"
  exit 1
fi
echo "no std::filesystem symbols"

rm -rf Payload RealAI.ipa
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/RealAI.app Payload/
zip -qry RealAI.ipa Payload
echo "Build: $MODE"
echo "Build: **$MODE**" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
