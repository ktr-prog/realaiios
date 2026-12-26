#!/bin/bash
# The original ONNX Runtime 1.16.x pod archives (last release for iOS 12) moved.
# Read the podspecs, find a host that still serves the archives, write local podspecs to .pods/.
set -u
mkdir -p .pods
pod repo add-cdn trunk https://cdn.cocoapods.org/ >/dev/null 2>&1 || true
for name in onnxruntime-c onnxruntime-objc; do
  echo "== $name versions: $(pod trunk info $name 2>/dev/null | grep -oE '^ +- [0-9.]+' | tr -d ' -' | tr '\n' ' ')"
done
HOSTS="https://download.onnxruntime.ai https://onnxruntimepackages.z14.web.core.windows.net https://onnxruntimepackages.blob.core.windows.net/pods"
for ver in 1.18.0 1.17.3 1.17.1 1.17.0 1.16.3; do
  ok=1
  for name in onnxruntime-c onnxruntime-objc; do
    pod spec cat $name --version=$ver > .pods/$name.orig.json 2>/dev/null || { ok=0; break; }
    url=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["source"]["http"])' .pods/$name.orig.json)
    file=${url##*/}
    found=""
    ios=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["platforms"]["ios"])' .pods/$name.orig.json)
    [ "$ios" = "12.0" ] || [ "$ios" = "11.0" ] || { echo "$name $ver needs iOS $ios"; ok=0; break; }
    for h in $(dirname "$url") $HOSTS; do
      if curl -fsIL --max-time 30 "$h/$file" >/dev/null 2>&1; then found="$h/$file"; break; fi
    done
    echo "$name $ver: original $url -> ${found:-not found}"
    [ -n "$found" ] || { ok=0; break; }
    python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));d["source"]["http"]=sys.argv[2];d["source"].pop("sha256",None);json.dump(d,open(sys.argv[3],"w"))' \
      .pods/$name.orig.json "$found" .pods/$name.podspec.json
    python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));print("  platforms",d.get("platforms"),"deps",d.get("dependencies"))' .pods/$name.orig.json
  done
  if [ $ok = 1 ]; then echo "ORT pods $ver"; exit 0; fi
  rm -f .pods/*.podspec.json
done
echo "no ONNX Runtime archive for iOS 12 reachable"
for ver in 1.17.0 1.18.0 1.19.0 1.20.0; do
  pod spec cat onnxruntime-c --version=$ver 2>/dev/null | python3 -I -c 'import json,sys;d=json.load(sys.stdin);print(d["version"],d.get("platforms"),d["source"])' || true
done
exit 1
