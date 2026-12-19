LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_XXH3 -DXXH_NO_STDLIB \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/delta_codec.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/simd_diffs.c Makefile
	$(LDC) $(DFLAGS) -c -of=delta_d.o $(DSRCS)
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c src/simd_diffs.c -o simd_diffs.o
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all \
		delta_d.o simd_diffs.o glorp_shim.o xxhash.o -o $(TARGET)
	rm -f delta_d.o simd_diffs.o glorp_shim.o xxhash.o

clean:
	rm -f $(TARGET) delta_d.o simd_diffs.o glorp_shim.o xxhash.o
