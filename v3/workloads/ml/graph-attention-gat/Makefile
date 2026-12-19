CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
	-fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
	-mmultivalue -mreference-types -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/graph_gen.o obj/gat_layer.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/graph_gen.o: src/graph_gen.cpp src/gat.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/gat_layer.o: src/gat_layer.cpp src/gat.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/gat.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/gat_mm.wasm: src/gat_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/gat_mm.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/gat_mm.wasm env \
		--enable-tail-call --enable-multimemory --enable-exception-handling \
		--enable-reference-types --enable-relaxed-simd --enable-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-extended-const --enable-mutable-globals -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
