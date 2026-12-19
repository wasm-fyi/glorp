CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm64 -Oz -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const \
          -nostdlib -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_XXH3 -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-parameter

LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SRCS := src/lhash.c src/main.c \
        $(SHIM_DIR)/glorp_shim.c \
        $(VENDOR_DIR)/xxHash/xxhash.c

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/lhash.h Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $@
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm *.o
