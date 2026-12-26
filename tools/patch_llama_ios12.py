"""Removes llama.cpp's dynamic backend loading, the only user of std::filesystem (iOS 13+).
A static iOS build never loads backends from disk, so nothing is lost. Fails loudly if upstream changed."""
import sys, re, pathlib

root = pathlib.Path(sys.argv[1]) / "ggml" / "src"

def must_replace(text, old, new, name):
    if old not in text:
        sys.exit(f"patch_llama_ios12: '{old[:50]}' not found in {name}")
    return text.replace(old, new)

# 1. dl helper header: no filesystem, plain C string paths
h = root / "ggml-backend-dl.h"
t = h.read_text()
t = must_replace(t, "#include <filesystem>", "#include <memory>", h.name)
t = must_replace(t, "namespace fs = std::filesystem;", "", h.name)
t = must_replace(t, "dl_load_library(const fs::path & path);", "dl_load_library(const char * path);", h.name)
h.write_text(t)

# 2. dl helper implementation (Apple only)
(root / "ggml-backend-dl.cpp").write_text('''#include "ggml-backend-dl.h"
dl_handle * dl_load_library(const char * path) { return dlopen(path, RTLD_NOW | RTLD_LOCAL); }
void * dl_get_sym(dl_handle * handle, const char * name) { return dlsym(handle, name); }
const char * dl_error() { const char * r = dlerror(); return r != nullptr ? r : ""; }
''')

# 3. registry: drop path helpers and directory scanning
r = root / "ggml-backend-reg.cpp"
t = r.read_text()
t = must_replace(t, "#include <filesystem>\n", "", r.name)
t = must_replace(t, "namespace fs = std::filesystem;", "", r.name)
start = t.index("static std::string path_str(const fs::path & path) {")
end = t.index("struct ggml_backend_reg_entry {")
t = t[:start] + "static std::string path_str(const char * path) { return path ? path : \"\"; }\n\n" + t[end:]
t = must_replace(t, "ggml_backend_reg_t load_backend(const fs::path & path, bool silent) {",
                 "ggml_backend_reg_t load_backend(const char * path, bool silent) {", r.name)
start = t.index("static fs::path get_executable_path() {")
end = t.index("void ggml_backend_load_all() {")
t = t[:start] + "static ggml_backend_reg_t ggml_backend_load_best(const char *, bool, const char *) { return nullptr; }\n\n" + t[end:]
if "fs::" in t:
    sys.exit("patch_llama_ios12: fs:: still used in ggml-backend-reg.cpp")
r.write_text(t)
print("patch_llama_ios12: OK")

# 4. Gemma 4: per-layer embedding table from a side file (read row by row with pread), so the
#    ~1-2 GB table never has to be mapped into the app's small iOS address space.
src = pathlib.Path(sys.argv[1]) / "src" / "models" / "gemma4.cpp"
t = src.read_text()
t = must_replace(t,
    "per_layer_tok_embd   = create_tensor(tn(LLM_TENSOR_PER_LAYER_TOKEN_EMBD, \"weight\"),    {n_embd_per_layer * n_layer, n_vocab}, TENSOR_READ_LAZY);",
    "const char * ple_side = getenv(\"LLAMA_PLE_SIDECAR\");\n"
    "        const bool ple_ext = ple_side && *ple_side;\n"
    "        per_layer_tok_embd   = create_tensor(tn(LLM_TENSOR_PER_LAYER_TOKEN_EMBD, \"weight\"),    {n_embd_per_layer * n_layer, ple_ext ? 1 : n_vocab}, ple_ext ? 0 : TENSOR_READ_LAZY);",
    src.name)
helper = r'''
#include <fcntl.h>
#include <unistd.h>
#include <cstring>
#include <string>
#include <vector>

// Side file written by the iOS app: "KPLE", u32 version, u32 ggml type, u64 ne0, u64 rows, u64 row bytes, data at 64.
struct ple_sidecar {
    std::string path;
    int fd = -1;
    uint32_t type = 0;
    int64_t ne0 = 0;
    int64_t nrows = 0;
    size_t row_bytes = 0;
    bool ok = false;
};

static ple_sidecar & ple_sc() {
    static ple_sidecar sc;
    const char * p = getenv("LLAMA_PLE_SIDECAR");
    const std::string want = (p && *p) ? p : "";
    if (want != sc.path) {
        if (sc.fd >= 0) { close(sc.fd); }
        sc = ple_sidecar();
        sc.path = want;
        if (!want.empty()) {
            sc.fd = open(want.c_str(), O_RDONLY);
            unsigned char h[64];
            if (sc.fd >= 0 && pread(sc.fd, h, 64, 0) == 64 && memcmp(h, "KPLE", 4) == 0) {
                uint64_t a, b, c;
                memcpy(&sc.type, h + 8, 4);
                memcpy(&a, h + 16, 8); memcpy(&b, h + 24, 8); memcpy(&c, h + 32, 8);
                sc.ne0 = (int64_t) a; sc.nrows = (int64_t) b; sc.row_bytes = (size_t) c;
                sc.ok = sc.ne0 > 0 && sc.nrows > 0 && sc.row_bytes > 0;
            }
        }
    }
    return sc;
}

static void ple_fill(ggml_tensor * rows, const int32_t * ids, int n) {
    ple_sidecar & sc = ple_sc();
    std::vector<unsigned char> q(sc.row_bytes);
    std::vector<float> f((size_t) sc.ne0 * n);
    const auto * tr = ggml_get_type_traits((ggml_type) sc.type);
    for (int i = 0; i < n; i++) {
        int64_t id = ids ? ids[i] : 0;
        if (id < 0 || id >= sc.nrows) { id = 0; }
        if (pread(sc.fd, q.data(), sc.row_bytes, 64 + (off_t) id * (off_t) sc.row_bytes) != (ssize_t) sc.row_bytes) {
            memset(q.data(), 0, sc.row_bytes);
        }
        float * dst = f.data() + (size_t) i * sc.ne0;
        if (sc.type == GGML_TYPE_F32) {
            memcpy(dst, q.data(), (size_t) sc.ne0 * sizeof(float));
        } else if (tr && tr->to_float) {
            tr->to_float(q.data(), dst, sc.ne0);
        } else {
            memset(dst, 0, (size_t) sc.ne0 * sizeof(float));
        }
    }
    ggml_backend_tensor_set(rows, f.data(), 0, f.size() * sizeof(float));
}

class llm_graph_input_gemma4_ple : public llm_graph_input_i {'''
t = must_replace(t, "\nclass llm_graph_input_gemma4_ple : public llm_graph_input_i {", helper, src.name)
t = must_replace(t, '''    void set_input(const llama_ubatch * ubatch) override {
        ggml_tensor * ple = model.per_layer_tok_embd;
''', '''    void set_input(const llama_ubatch * ubatch) override {
        if (rows) {
            ple_fill(rows, ubatch->token, ubatch->token ? (int) ubatch->n_tokens : 1);
            return;
        }
        ggml_tensor * ple = model.per_layer_tok_embd;
''', src.name)
t = must_replace(t, '''    bool can_reuse(const llm_graph_params & params) override {
        return''', '''    bool can_reuse(const llm_graph_params & params) override {
        if (rows) {
            return rows->ne[1] == (params.ubatch.token ? (int64_t) params.ubatch.n_tokens : 1);
        }
        return''', src.name)
t = must_replace(t, "    ggml_tensor * tokens = nullptr;\n    ggml_tensor * token0 = nullptr;\n",
                 "    ggml_tensor * tokens = nullptr;\n    ggml_tensor * token0 = nullptr;\n    ggml_tensor * rows   = nullptr;\n", src.name)
t = must_replace(t, '''    ggml_tensor * inp_per_layer;
    // mixed ubatch''', '''    ggml_tensor * inp_per_layer;
    if (ple_sc().ok) {
        inp->rows = ggml_new_tensor_2d(ctx0, GGML_TYPE_F32, ple_sc().ne0, ubatch.token ? ubatch.n_tokens : 1);
        ggml_set_input(inp->rows);
        cb(inp->rows, "inp_per_layer_sidecar", -1);
        inp_per_layer = inp->rows;
        res->add_input(std::move(inp));
        return inp_per_layer;
    }
    // mixed ubatch''', src.name)
src.write_text(t)
print("patch_llama_ios12: Gemma 4 side file OK")

# 5. Map the model into address space the app reserved right at launch (before it got fragmented),
#    and give it back as a reservation instead of freeing it, so a later reload fits again.
mm = pathlib.Path(sys.argv[1]) / "src" / "llama-mmap.cpp"
t = mm.read_text()
helper = r'''
#if defined(_POSIX_MAPPED_FILES)
#include <cstdio>
// "LLAMA_MMAP_RESERVED=<address>:<size>" is set by the iOS app (PROT_NONE reservation made at launch).
static bool llama_reserved_range(void ** base, size_t * size) {
    const char * r = getenv("LLAMA_MMAP_RESERVED");
    void * b = nullptr;
    size_t s = 0;
    if (!r || sscanf(r, "%p:%zu", &b, &s) != 2 || !b || !s) { return false; }
    *base = b;
    *size = s;
    return true;
}

static int llama_release_range(void * p, size_t len) {
    void * b; size_t s;
    if (llama_reserved_range(&b, &s) && (char *) p >= (char *) b && (char *) p + len <= (char *) b + s) {
        void * r = mmap(p, len, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0);
        return r == MAP_FAILED ? -1 : 0;
    }
    return munmap(p, len);
}
#endif

struct llama_mmap::impl {'''
t = must_replace(t, "\nstruct llama_mmap::impl {", helper, mm.name)
t = must_replace(t, "        addr = mmap(NULL, file->size(), PROT_READ, flags, fd, 0);\n",
    "        addr = MAP_FAILED;\n"
    "        {\n"
    "            void * rb; size_t rs;\n"
    "            if (llama_reserved_range(&rb, &rs) && rs >= file->size()) {\n"
    "                addr = mmap(rb, file->size(), PROT_READ, flags | MAP_FIXED, fd, 0);\n"
    "            }\n"
    "        }\n"
    "        if (addr == MAP_FAILED) { addr = mmap(NULL, file->size(), PROT_READ, flags, fd, 0); }\n", mm.name)
t = must_replace(t, "        if (munmap(next_page_start, len)) {", "        if (llama_release_range(next_page_start, len)) {", mm.name)
t = must_replace(t, "            if (munmap((char *) addr + frag.first, frag.second - frag.first)) {",
                 "            if (llama_release_range((char *) addr + frag.first, frag.second - frag.first)) {", mm.name)
mm.write_text(t)
print("patch_llama_ios12: reserved mapping OK")
