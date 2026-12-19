CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mtail-call -mextended-const \
                -nostdlib -I../../../../shared/wasm_shim \
                -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/BLAKE3/c \
                -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
                -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := -Wl,--no-entry -Wl,--export-dynamic -Wl,--export=benchmark -Wl,-z,stack-size=1048576

CPP_SRCS := src/shake256.cpp src/fft_simd.cpp src/ntru_keygen.cpp \
            src/falcon_tree.cpp src/sampler.cpp src/codec_verify.cpp src/main.cpp

C_SRCS   := ../../../../shared/wasm_shim/glorp_shim.c \
            ../../../../shared/wasm_shim/glorp_math_fmt.c \
            ../../../../vendor/BLAKE3/c/blake3.c \
            ../../../../vendor/BLAKE3/c/blake3_dispatch.c \
            ../../../../vendor/BLAKE3/c/blake3_portable.c

OBJS := shake256.o fft_simd.o ntru_keygen.o falcon_tree.o sampler.o \
        codec_verify.o main.o glorp_shim.o glorp_math_fmt.o \
        blake3.o blake3_dispatch.o blake3_portable.o

.PHONY: all clean

all: out.wasm

shake256.o: src/shake256.cpp src/shake256.hpp src/falcon_params.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

fft_simd.o: src/fft_simd.cpp src/fft_simd.hpp src/falcon_params.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

ntru_keygen.o: src/ntru_keygen.cpp src/ntru_keygen.hpp src/fft_simd.hpp src/falcon_params.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

falcon_tree.o: src/falcon_tree.cpp src/falcon_tree.hpp src/fft_simd.hpp src/falcon_params.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

sampler.o: src/sampler.cpp src/sampler.hpp src/fft_simd.hpp src/falcon_params.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

codec_verify.o: src/codec_verify.cpp src/codec_verify.hpp src/fft_simd.hpp src/ntru_keygen.hpp src/sampler.hpp src/falcon_params.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/falcon_params.hpp src/shake256.hpp src/fft_simd.hpp src/ntru_keygen.hpp src/falcon_tree.hpp src/codec_verify.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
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
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f $(OBJS) out.wasm
