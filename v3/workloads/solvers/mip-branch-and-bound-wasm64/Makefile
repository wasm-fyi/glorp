C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
CLANGFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all
SRCS := src/mem.c3 src/mip_types.c3 src/dual_simplex.c3 src/presolve_probe.c3 src/heuristics.c3 src/branch_and_bound.c3 src/instances.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CLANGFLAGS) -o $(TARGET) llvm/wasm64/*.ll
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
