CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -fno-builtin -nostdlib -Wall -Wextra \
                -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/main.o: src/main.cpp src/interpolator.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --export=memory \
		--allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/interp_mm.wasm: src/interp_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/interp_mm.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/interp_mm.wasm env \
		--enable-memory64 --enable-multimemory --enable-relaxed-simd --enable-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-mutable-globals --enable-reference-types -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
