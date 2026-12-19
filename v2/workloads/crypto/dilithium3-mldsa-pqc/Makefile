C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Oz
CLANGFLAGS := --target=wasm32 -Oz -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all
SRCS := src/mem.c3 src/params.c3 src/fips202.c3 src/ntt.c3 src/packing.c3 src/sampling.c3 src/mldsa.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CLANGFLAGS) -o $(TARGET) llvm/wasm32/*.ll
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
