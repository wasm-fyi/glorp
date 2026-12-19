LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+extended-const,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -msimd128 -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
          -DXXH_NO_STDLIB -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR)/include -I$(XXH_DIR)

SRCS := src/types.d src/online_learner.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c src/pa_mm.wat Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o obj/wasm_rt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -o obj/d_part.wasm obj/bench.o obj/wasm_rt.o obj/xxhash.o
	$(WASM_TOOLS) parse src/pa_mm.wat -o obj/pa_mm.wasm
	$(WASM_MERGE) obj/d_part.wasm env obj/pa_mm.wasm env \
		--enable-memory64 --enable-multimemory --enable-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-multivalue --enable-mutable-globals -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
