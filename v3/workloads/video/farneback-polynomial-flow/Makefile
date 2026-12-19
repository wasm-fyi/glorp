LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+relaxed-simd,+extended-const,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
          -I../../../../shared/wasm_shim/include -I$(XXH_DIR)

SRCS := src/types.d src/poly_expand.d src/flow_solve.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c src/farneback_hints.wat Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o obj/wasm_rt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -o obj/d_part.wasm obj/bench.o obj/wasm_rt.o obj/xxhash.o
	$(WASM_TOOLS) parse src/farneback_hints.wat -o obj/farneback_hints.wasm
	$(WASM_MERGE) obj/d_part.wasm env obj/farneback_hints.wasm env \
		--enable-memory64 --enable-simd --enable-relaxed-simd --enable-extended-const \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --all-features -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
