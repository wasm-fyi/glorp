CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm32 -O2 -std=c11 -nostdlib \
          -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const -mtail-call \
          -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
          -DGLORP_HEAP_BYTES=8388608u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
          -I$(VENDOR_DIR)/stb -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-function
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic -Wl,--gc-sections -Wl,--strip-all

SRCS := src/scene.c src/voxelizer.c src/cone_trace.c src/main.c \
        $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/vxgi.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $@

clean:
	rm -f out.wasm *.o
