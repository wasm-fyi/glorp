CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
BLAKE3_DIR := ../../../../vendor/BLAKE3/c

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=1048576u \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(BLAKE3_DIR) \
                -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
                -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)

OBJS := obj/banderwagon.o obj/barycentric.o obj/ipa.o obj/main.o \
        obj/glorp_shim.o obj/blake3.o obj/blake3_dispatch.o obj/blake3_portable.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/banderwagon.o: src/banderwagon.cpp src/banderwagon.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/barycentric.o: src/barycentric.cpp src/barycentric.hpp src/banderwagon.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/ipa.o: src/ipa.cpp src/ipa.hpp src/barycentric.hpp src/banderwagon.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/ipa.hpp src/barycentric.hpp src/banderwagon.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/blake3.o: $(BLAKE3_DIR)/blake3.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_dispatch.o: $(BLAKE3_DIR)/blake3_dispatch.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_portable.o: $(BLAKE3_DIR)/blake3_portable.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=1048576 $(OBJS) -o $@

obj/ipa_hints.wasm: src/ipa_hints.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/ipa_hints.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm main obj/ipa_hints.wasm ipa_hints -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
