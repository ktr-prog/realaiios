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
