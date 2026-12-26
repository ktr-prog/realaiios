// Only used when llama.cpp is part of the build (see project.yml, lines marked LLAMA).
#include "llama.h"
#if __has_include("onnxruntime_c_api.h")
#include "../ORT/ort_bridge.h"
#endif
