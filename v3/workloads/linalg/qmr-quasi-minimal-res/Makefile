CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR   := ../../../../shared/wasm_shim
BLAKE3_DIR := ../../../../vendor/BLAKE3/c

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=8388608u \
                -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
                -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0 \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(BLAKE3_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o \
        obj/blake3.o obj/blake3_dispatch.o obj/blake3_portable.o \
        obj/sparse_csr.o obj/bilanczos.o obj/qmr_solver.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/blake3.o: $(BLAKE3_DIR)/blake3.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_dispatch.o: $(BLAKE3_DIR)/blake3_dispatch.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_portable.o: $(BLAKE3_DIR)/blake3_portable.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sparse_csr.o: src/sparse_csr.cpp src/qmr.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bilanczos.o: src/bilanczos.cpp src/qmr.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/qmr_solver.o: src/qmr_solver.cpp src/qmr.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/qmr.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/qmr_mm.wasm: src/qmr_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/qmr_mm.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/qmr_mm.wasm env -o $@
	wasm-tools validate --features=wasm3 $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
