# Writes a copy of project.yml with ONNX Runtime (vendor/ort) added to the LLAMA settings lines.
import sys
src, dst = sys.argv[1], sys.argv[2]
out = []
for line in open(src, encoding="utf-8"):
    if "HEADER_SEARCH_PATHS" in line and "# LLAMA" in line:
        line = line.replace('/vendor/llama/include"', '/vendor/llama/include $(PROJECT_DIR)/vendor/ort/include"')
    elif "LIBRARY_SEARCH_PATHS" in line and "# LLAMA" in line:
        line = line.replace('/vendor/llama/lib"', '/vendor/llama/lib $(PROJECT_DIR)/vendor/ort/lib"')
    elif "OTHER_LDFLAGS" in line and "# LLAMA" in line:
        line = line.replace('-framework Accelerate"', '-framework Accelerate -lonnxruntime -framework CoreML -framework Foundation"')
    elif "SWIFT_ACTIVE_COMPILATION_CONDITIONS" in line and "# LLAMA" in line:
        line = line.replace('HAVE_LLAMA"', 'HAVE_LLAMA HAVE_ORT"')
    out.append(line)
text = "".join(out)
assert text.count("vendor/ort") == 2 and "HAVE_ORT" in text and "-lonnxruntime" in text
open(dst, "w", encoding="utf-8").write(text)
