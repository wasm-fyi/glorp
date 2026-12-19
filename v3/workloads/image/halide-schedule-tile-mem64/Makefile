LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -DNDEBUG -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

SRCS := src/pipeline_types.d src/tile_cache.d src/halide_sched.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/simd_kernels.c $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXH_DIR)/xxhash.c Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/bench.o $(SRCS)
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c src/simd_kernels.c -o obj/simd_kernels.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) \
		obj/bench.o obj/simd_kernels.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
