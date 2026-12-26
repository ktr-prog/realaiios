// Reserves address space for the model right when the app starts, before anything else fragments it.
// iOS 12 gives an app only a small address space; later the largest free block can be too small for the
// model even though it would have fit at launch. llama.cpp maps the file into this reservation (MAP_FIXED).
#include <sys/mman.h>
#include <sys/stat.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "AddressReserve.h"

static void *kai_base = NULL;
static size_t kai_size = 0;

int kai_reserve_for_file(const char *path) {
    struct stat st;
    if (path == NULL || stat(path, &st) != 0 || st.st_size <= 0) { return 0; }
    size_t need = (((size_t) st.st_size + (16u << 20)) + 0xFFFFu) & ~(size_t) 0xFFFFu;
    if (kai_base != NULL && kai_size >= need) { return 1; }
    if (kai_base != NULL) { munmap(kai_base, kai_size); kai_base = NULL; kai_size = 0; }
    void *p = mmap(NULL, need, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) { unsetenv("LLAMA_MMAP_RESERVED"); return 0; }
    kai_base = p;
    kai_size = need;
    char buf[64];
    snprintf(buf, sizeof buf, "%p:%zu", p, need);
    setenv("LLAMA_MMAP_RESERVED", buf, 1);
    return 1;
}

size_t kai_reserved_size(void) { return kai_size; }

__attribute__((constructor)) static void kai_reserve_at_launch(void) {
    const char *home = getenv("HOME");
    if (home == NULL) { return; }
    char path[1024];
    snprintf(path, sizeof path, "%s/Documents/k-AI.gguf", home);
    struct stat st;
    // only once the model has been prepared (side file present); the unprepared file is far too big anyway
    char side[1024];
    snprintf(side, sizeof side, "%s/Documents/k-AI.ple", home);
    if (stat(side, &st) != 0) { return; }
    kai_reserve_for_file(path);
}
