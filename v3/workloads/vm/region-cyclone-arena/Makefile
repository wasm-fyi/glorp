LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mtail-call -mbulk-memory -msign-ext \
          -mnontrapping-fptoint -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/region_rt.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/eval_tail.c Makefile
	$(LDC) $(DFLAGS) -c -of=region_d.o $(DSRCS)
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c src/eval_tail.c -o eval_tail.o
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all \
		region_d.o eval_tail.o glorp_shim.o xxhash.o -o $(TARGET)
	rm -f region_d.o eval_tail.o glorp_shim.o xxhash.o

clean:
	rm -f $(TARGET) region_d.o eval_tail.o glorp_shim.o xxhash.o
