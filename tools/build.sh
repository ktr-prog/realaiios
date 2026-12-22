#!/bin/bash
# Builds the unsigned IPA. First with ONNX Runtime (Supertonic voice); if that
# fails, again without it (system German voice only), so you always get an IPA.
set -u
cd "$(dirname "$0")/.."

SDK_ARGS=(-project RealAI.xcodeproj -scheme RealAI -configuration Release
          -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build
          CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")

build() {  # $1 = spec file, $2 = log name
  rm -rf build RealAI.xcodeproj
  xcodegen generate --spec "$1" || return 1
  xcodebuild "${SDK_ARGS[@]}" build > "$2" 2>&1
  local rc=$?
  tail -n 25 "$2"
  if [ $rc -ne 0 ]; then
    echo "---- errors ----"
    grep -E "error:|error " "$2" | head -40
  fi
  return $rc
}

MODE="supertonic"
if ! build project.yml build-ort.log; then
  echo "::warning::Build with ONNX Runtime failed - retrying with system voice only"
  sed '/# ORT/d' project.yml > project-noort.yml
  MODE="system-voice-only"
  if ! build project-noort.yml build-fallback.log; then
    echo "::error::Both builds failed. See the uploaded logs."
    exit 1
  fi
fi

APP="build/Build/Products/Release-iphoneos/RealAI.app"
test -d "$APP" || { echo "::error::RealAI.app not found"; exit 1; }
rm -rf Payload RealAI.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry RealAI.ipa Payload
echo "Build mode: $MODE"
echo "Build mode: **$MODE**" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
