#!/bin/bash
# Builds the unsigned IPA (RealAI.ipa).
#  1. llama.cpp (meaning model) + ONNX Runtime via CocoaPods (Supertonic voice)
#  2. if the pods fail: llama.cpp only (Supertonic shows "not in build")
#  3. if llama.cpp fails too: plain app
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
  tail -n 15 "$2"
  if [ $rc -ne 0 ]; then echo "---- errors ($2) ----"; grep -E "error:|Undefined symbols|undefined reference" "$2" | sort -u | head -40; fi
  return $rc
}

check_ios12() {
  local BIN=build/Build/Products/Release-iphoneos/RealAI.app/RealAI
  otool -l "$BIN" | grep -A4 -E "LC_VERSION_MIN_IPHONEOS|LC_BUILD_VERSION" | grep -E "version|minos" | head -2
  if nm -um "$BIN" | grep -E "__fs10filesystem|filesystem_error"; then
    echo "::warning::binary uses std::filesystem (iOS 13+)"
    return 1
  fi
  echo "no std::filesystem symbols"
}

LLAMA=0
if bash tools/build_llama.sh > build-llama.log 2>&1; then LLAMA=1; tail -n 3 build-llama.log; else
  echo "::warning::llama.cpp build for iOS 12 failed"; grep -E "error|Error" build-llama.log | head -30; fi
ORT=0
if [ $LLAMA = 1 ]; then
  if bash tools/fetch_ort.sh > build-ort.log 2>&1 && python3 -I tools/add_ort.py project.yml project-ort.yml; then ORT=1; fi
  cat build-ort.log
fi
sed '/# LLAMA/d' project.yml > project-nollm.yml

MODE=""
if [ $ORT = 1 ] && build project-ort.yml build-app.log && check_ios12; then
  MODE="Bedeutungs-Modell + Supertonic"
elif [ $LLAMA = 1 ] && { rm -rf vendor/ort; build project.yml build-app-noort.log; } && check_ios12; then
  echo "::warning::built without ONNX Runtime (no Supertonic)"
  MODE="Bedeutungs-Modell, ohne Supertonic"
elif build project-nollm.yml build-fallback.log; then
  MODE="ohne Modelle"
else
  echo "::error::Build failed"; exit 1
fi

rm -rf Payload RealAI.ipa
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/RealAI.app Payload/
zip -qry RealAI.ipa Payload
echo "Build: $MODE"
echo "Build: **$MODE**" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
