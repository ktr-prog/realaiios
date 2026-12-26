#!/bin/bash
# std::filesystem is iOS 13+, but llama.cpp only uses it for loading backends from disk, which a
# static build never does. _LIBCPP_DISABLE_AVAILABILITY lets it compile for iOS 12 (calls are bound lazily).
# Builds llama.cpp as one static library for iOS 12 (arm64, CPU only, no Metal).
set -eu
cd "$(dirname "$0")/.."
rm -rf .llama-src .llama-build vendor/llama
git clone --depth 1 https://github.com/ggml-org/llama.cpp .llama-src
(cd .llama-src && git log -1 --format='llama.cpp commit %h (%cd)')
cmake -S .llama-src -B .llama-build \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_CXX_FLAGS="-D_LIBCPP_DISABLE_AVAILABILITY" -DCMAKE_C_FLAGS="-D_LIBCPP_DISABLE_AVAILABILITY" \
  -DGGML_METAL=OFF -DGGML_BLAS=OFF -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF
cmake --build .llama-build --config Release --target llama -j 3
mkdir -p vendor/llama/lib vendor/llama/include
LIBS=$(find .llama-build -name "*.a")
echo "static libs:"; echo "$LIBS"
libtool -static -o vendor/llama/lib/libllama_all.a $LIBS
cp .llama-src/include/llama.h vendor/llama/include/
cp .llama-src/ggml/include/*.h vendor/llama/include/
echo "llama.cpp OK"
