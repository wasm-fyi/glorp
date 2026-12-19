CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Oz \
          -mtail-call -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -nostdlib -fno-builtin \
          -DGLORP_HEAP_BYTES=4194304 \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
          -Wall -Wextra -Werror

LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SRCS := src/corpus.c src/decoder.c src/cfg_lifter.c src/pgo_opt.c src/emitter.c src/main.c
SHIM_SRCS := $(SHIM_DIR)/glorp_shim.c $(XXH_DIR)/xxhash.c

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/wasm_ir.h Makefile
	$(CC) $(CFLAGS) -Wno-unused-function -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-function -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(CC) $(CFLAGS) $(SRCS) glorp_shim.o xxhash.o $(LDFLAGS) -o $@
	rm -f glorp_shim.o xxhash.o

clean:
	rm -f out.wasm *.o
