#!/bin/bash
# Fetches the ONNX Runtime iOS build from the NuGet package (NuGet never deletes versions,
# the CocoaPods archives were removed). Result: vendor/ort/include + vendor/ort/lib/libonnxruntime.a
set -eu
rm -rf vendor/ort .ort-dl
mkdir -p vendor/ort/include vendor/ort/lib .ort-dl
for ver in 1.18.0 1.17.3 1.16.3; do
  url="https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$ver/microsoft.ml.onnxruntime.$ver.nupkg"
  if curl -fsSL --retry 2 -o .ort-dl/ort.nupkg "$url"; then echo "NuGet ONNX Runtime $ver"; break; fi
  echo "NuGet $ver not available"; rm -f .ort-dl/ort.nupkg
done
[ -f .ort-dl/ort.nupkg ] || exit 1
mkdir -p .ort-dl/pkg && (cd .ort-dl/pkg && unzip -q ../ort.nupkg)
echo "iOS files in package:"; find .ort-dl/pkg -ipath "*ios*" | head -20
xz=$(find .ort-dl/pkg -iname "*.xcframework.zip" | grep -i ios | head -1 || true)
[ -n "$xz" ] || xz=$(find .ort-dl/pkg -iname "*.xcframework.zip" | head -1 || true)
if [ -n "$xz" ]; then mkdir -p .ort-dl/xc && (cd .ort-dl/xc && unzip -q "$OLDPWD/$xz"); root=.ort-dl/xc; else root=.ort-dl/pkg; fi
slice=$(find "$root" -type d -name "ios-arm64" | head -1)
[ -n "$slice" ] || { echo "no ios-arm64 slice"; find "$root" -maxdepth 4 | head -30; exit 1; }
echo "slice: $slice"; ls -la "$slice"
fw=$(find "$slice" -maxdepth 1 -name "*.framework" | head -1)
if [ -n "$fw" ]; then
  bin="$fw/$(basename "$fw" .framework)"
  hdr="$fw/Headers"
  [ -d "$hdr" ] || hdr=$(find "$root" -type d -name Headers | head -1)
else
  bin=$(find "$slice" -name "*.a" | head -1)
  hdr=$(find "$root" -type d -name Headers | head -1)
fi
file "$bin"
file "$bin" | grep -q "ar archive" || { echo "not a static library - would need embedding"; exit 1; }
lipo "$bin" -thin arm64 -output vendor/ort/lib/libonnxruntime.a 2>/dev/null || cp "$bin" vendor/ort/lib/libonnxruntime.a
file vendor/ort/lib/libonnxruntime.a
find "$hdr" -name "*.h" -exec cp {} vendor/ort/include/ \;
ls vendor/ort/include
grep -m1 "define ORT_API_VERSION" vendor/ort/include/onnxruntime_c_api.h
echo "min iOS of objects:"
mkdir -p .ort-dl/obj && (cd .ort-dl/obj && ar -x "$OLDPWD/vendor/ort/lib/libonnxruntime.a" 2>/dev/null; ls | head -3)
o=$(ls .ort-dl/obj/*.o 2>/dev/null | head -1)
[ -n "$o" ] && otool -l "$o" | grep -A4 -E "LC_VERSION_MIN_IPHONEOS|LC_BUILD_VERSION" | grep -E "minos|version" | head -2
rm -rf .ort-dl
