CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -mtail-call \
          -nostdlib -DGLORP_HEAP_BYTES=25165824u -DXXH_NO_XXH3 \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
          -I$(VENDOR_DIR)/lz4/lib -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-parameter

LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic -Wl,-z,stack-size=262144

SRCS := src/bloom.c src/memtable.c src/sstable.c src/compaction.c src/main.c \
        $(SHIM_DIR)/glorp_shim.c \
        $(VENDOR_DIR)/lz4/lib/lz4.c \
        $(VENDOR_DIR)/xxHash/xxhash.c

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/lsm.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $@
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm *.o
