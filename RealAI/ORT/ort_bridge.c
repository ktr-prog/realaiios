#include "ort_bridge.h"
#if __has_include("onnxruntime_c_api.h")
#include "onnxruntime_c_api.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const OrtApi *api(void) {
    static const OrtApi *a = NULL;
    if (!a) a = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    return a;
}

static int failed(OrtStatus *s, char *err, int n) {
    if (!s) return 0;
    snprintf(err, (size_t)n, "%s", api()->GetErrorMessage(s));
    api()->ReleaseStatus(s);
    return 1;
}

void *ra_ort_env(char *err, int n) {
    if (!api()) { snprintf(err, (size_t)n, "ONNX Runtime API nicht verfügbar"); return NULL; }
    OrtEnv *env = NULL;
    if (failed(api()->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "realai", &env), err, n)) return NULL;
    return env;
}

void *ra_ort_session(void *env, const char *path, int threads, char *err, int n) {
    OrtSessionOptions *opt = NULL;
    OrtSession *session = NULL;
    if (failed(api()->CreateSessionOptions(&opt), err, n)) return NULL;
    api()->SetIntraOpNumThreads(opt, threads);
    api()->SetInterOpNumThreads(opt, 1);
    api()->SetSessionGraphOptimizationLevel(opt, ORT_ENABLE_ALL);
    api()->DisableCpuMemArena(opt);  // less resident memory on a 2 GB device
    OrtStatus *st = api()->CreateSession((OrtEnv *)env, path, opt, &session);
    api()->ReleaseSessionOptions(opt);
    if (failed(st, err, n)) return NULL;
    return session;
}

void ra_ort_release_session(void *session) {
    if (session) api()->ReleaseSession((OrtSession *)session);
}

void ra_ort_free(void *p) { free(p); }

int ra_ort_run(void *session, int n_in, const char **names, const int *types,
               const void **data, const int64_t *const *shapes, const int *ranks,
               const char *out_name, float **out_data, int64_t *out_count,
               int64_t *out_shape, int *out_rank, char *err, int n) {
    if (n_in > 16) { snprintf(err, (size_t)n, "zu viele Eingaben"); return 1; }
    OrtMemoryInfo *mem = NULL;
    if (failed(api()->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem), err, n)) return 1;
    OrtValue *inputs[16] = {0};
    OrtValue *output = NULL;
    int rc = 1;
    for (int i = 0; i < n_in; i++) {
        int64_t count = 1;
        for (int d = 0; d < ranks[i]; d++) count *= shapes[i][d];
        size_t elem = types[i] == 1 ? sizeof(int64_t) : sizeof(float);
        ONNXTensorElementDataType t = types[i] == 1 ? ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64 : ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT;
        if (failed(api()->CreateTensorWithDataAsOrtValue(mem, (void *)data[i], (size_t)count * elem,
                                                         shapes[i], (size_t)ranks[i], t, &inputs[i]), err, n)) goto done;
    }
    if (failed(api()->Run((OrtSession *)session, NULL, names, (const OrtValue *const *)inputs, (size_t)n_in,
                          &out_name, 1, &output), err, n)) goto done;
    {
        OrtTensorTypeAndShapeInfo *info = NULL;
        if (failed(api()->GetTensorTypeAndShape(output, &info), err, n)) goto done;
        ONNXTensorElementDataType t;
        size_t rank = 0, count = 0;
        api()->GetTensorElementType(info, &t);
        api()->GetDimensionsCount(info, &rank);
        if (rank > 8) rank = 8;
        api()->GetDimensions(info, out_shape, rank);
        api()->GetTensorShapeElementCount(info, &count);
        api()->ReleaseTensorTypeAndShapeInfo(info);
        if (t != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) { snprintf(err, (size_t)n, "Ausgabe %s ist kein float (%d)", out_name, (int)t); goto done; }
        void *p = NULL;
        if (failed(api()->GetTensorMutableData(output, &p), err, n)) goto done;
        float *copy = (float *)malloc(count * sizeof(float) + 1);
        if (!copy) { snprintf(err, (size_t)n, "kein Speicher"); goto done; }
        memcpy(copy, p, count * sizeof(float));
        *out_data = copy;
        *out_count = (int64_t)count;
        *out_rank = (int)rank;
        rc = 0;
    }
done:
    for (int i = 0; i < n_in; i++) if (inputs[i]) api()->ReleaseValue(inputs[i]);
    if (output) api()->ReleaseValue(output);
    api()->ReleaseMemoryInfo(mem);
    return rc;
}
#endif
