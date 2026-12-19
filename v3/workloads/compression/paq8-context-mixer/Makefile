CC := /opt/homebrew/opt/llvm@20/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -DXXH_INLINE_ALL -DXXH_NO_XXH3 -Wall -Wextra -Wno-unused-function
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SRCS := src/tables.c src/models.c src/mixer.c src/arith.c src/main.c \
        $(SHIM_DIR)/glorp_shim.c

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/paq8.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $@

clean:
	rm -f out.wasm *.o
