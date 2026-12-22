#!/bin/bash
# Builds the unsigned IPA (RealAI.ipa).
set -u
cd "$(dirname "$0")/.."
rm -rf build RealAI.xcodeproj Payload RealAI.ipa
xcodegen generate || exit 1
xcodebuild -project RealAI.xcodeproj -scheme RealAI -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > build.log 2>&1
rc=$?
tail -n 25 build.log
if [ $rc -ne 0 ]; then echo "---- errors ----"; grep -E "error:" build.log | head -40; exit $rc; fi
mkdir -p Payload
cp -R build/Build/Products/Release-iphoneos/RealAI.app Payload/
zip -qry RealAI.ipa Payload
