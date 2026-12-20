LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mextended-const -mmultivalue -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
          -Wall -Wextra -Wno-unused-parameter

DSRCS := src/types.d src/corpus.d src/repair.d src/slp_index.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

$(TARGET): $(DSRCS) src/simd_cmp.c Makefile | obj
	$(LDC) $(DFLAGS) -c -of=obj/repair_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c src/simd_cmp.c -o obj/simd_cmp.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all \
		obj/repair_d.o obj/simd_cmp.o obj/glorp_shim.o obj/xxhash.o -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
