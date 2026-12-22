#!/bin/bash
# Builds the unsigned IPA. First with ONNX Runtime via CocoaPods (Supertonic voice);
# if that fails, again without it (system German voice only), so you always get an IPA.
set -u
cd "$(dirname "$0")/.."

COMMON=(-scheme RealAI -configuration Release -sdk iphoneos -destination 'generic/platform=iOS'
        -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")

report() {  # $1 = rc, $2 = log
  tail -n 25 "$2"
  if [ "$1" -ne 0 ]; then echo "---- errors ----"; grep -E "error:|error " "$2" | head -40; fi
}

build_with_ort() {
  rm -rf build RealAI.xcodeproj RealAI.xcworkspace Pods Podfile.lock
  xcodegen generate || return 1
  pod install --repo-update > build-pods.log 2>&1 || { tail -n 40 build-pods.log; return 1; }
  xcodebuild -workspace RealAI.xcworkspace "${COMMON[@]}" build > build-ort.log 2>&1
  local rc=$?; report $rc build-ort.log; return $rc
}

build_without_ort() {
  rm -rf build RealAI.xcodeproj RealAI.xcworkspace Pods Podfile.lock
  xcodegen generate || return 1
  xcodebuild -project RealAI.xcodeproj "${COMMON[@]}" build > build-fallback.log 2>&1
  local rc=$?; report $rc build-fallback.log; return $rc
}

MODE="supertonic"
if ! build_with_ort; then
  echo "::warning::Build with ONNX Runtime failed - retrying with system voice only"
  MODE="system-voice-only"
  build_without_ort || { echo "::error::Both builds failed. See the uploaded logs."; exit 1; }
fi

APP="build/Build/Products/Release-iphoneos/RealAI.app"
test -d "$APP" || { echo "::error::RealAI.app not found"; exit 1; }
rm -rf Payload RealAI.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry RealAI.ipa Payload
echo "Build mode: $MODE"
echo "Build mode: **$MODE**" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
