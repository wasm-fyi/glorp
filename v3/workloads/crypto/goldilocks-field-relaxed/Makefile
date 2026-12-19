CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mtail-call -mextended-const \
                -nostdlib -Isrc -I../../../../shared/wasm_shim \
                -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/BLAKE3/c \
                -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
                -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0 \
                -DGLORP_HEAP_BYTES=2097152u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := -Wl,--no-entry -Wl,--export-dynamic -Wl,--export=benchmark -Wl,--strip-all -Wl,-z,stack-size=262144

CPP_SRCS := src/goldilocks_simd.cpp src/ntt_poseidon.cpp src/main.cpp
C_SRCS   := ../../../../shared/wasm_shim/glorp_shim.c \
            ../../../../vendor/BLAKE3/c/blake3.c \
            ../../../../vendor/BLAKE3/c/blake3_dispatch.c \
            ../../../../vendor/BLAKE3/c/blake3_portable.c

OBJS := goldilocks_simd.o ntt_poseidon.o main.o glorp_shim.o \
        blake3.o blake3_dispatch.o blake3_portable.o

.PHONY: all clean

all: out.wasm

goldilocks_simd.o: src/goldilocks_simd.cpp src/goldilocks.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

ntt_poseidon.o: src/ntt_poseidon.cpp src/goldilocks.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/goldilocks.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

blake3.o: ../../../../vendor/BLAKE3/c/blake3.c
	$(CC) $(CFLAGS) -c $< -o $@

blake3_dispatch.o: ../../../../vendor/BLAKE3/c/blake3_dispatch.c
	$(CC) $(CFLAGS) -c $< -o $@

blake3_portable.o: ../../../../vendor/BLAKE3/c/blake3_portable.c
	$(CC) $(CFLAGS) -c $< -o $@

out.wasm: $(OBJS)
	$(CXX) --target=wasm32 -nostdlib $(LDFLAGS) $(OBJS) -o $@
	rm -f $(OBJS)
	wasm-tools validate --features=wasm3 out.wasm

clean:
	rm -f $(OBJS) out.wasm
