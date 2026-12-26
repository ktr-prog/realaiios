// Small C wrapper around the ONNX Runtime C API (only what Supertonic needs).
#ifndef ORT_BRIDGE_H
#define ORT_BRIDGE_H
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void *ra_ort_env(char *err, int errlen);
void *ra_ort_session(void *env, const char *path, int threads, char *err, int errlen);
void ra_ort_release_session(void *session);
/// types: 0 = float, 1 = int64. On success returns 0 and a malloc'd float buffer in out_data.
int ra_ort_run(void *session, int n_in, const char **names, const int *types,
               const void **data, const int64_t *const *shapes, const int *ranks,
               const char *out_name, float **out_data, int64_t *out_count,
               int64_t *out_shape, int *out_rank, char *err, int errlen);
void ra_ort_free(void *p);

#ifdef __cplusplus
}
#endif
#endif
