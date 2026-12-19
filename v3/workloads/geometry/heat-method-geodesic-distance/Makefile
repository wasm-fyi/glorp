LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+bulk-memory,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/arena.d src/mesh.d src/cotan.d src/sparse_cholesky.d src/heat_method.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/wasm_rt.c Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/heat_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o obj/wasm_rt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all \
		-o $(TARGET) obj/heat_d.o obj/wasm_rt.o obj/xxhash.o
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
