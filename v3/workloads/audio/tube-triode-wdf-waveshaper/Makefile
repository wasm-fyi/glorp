CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mtail-call \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -fno-builtin -nostdlib -Wall -Wextra -DNDEBUG \
                -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR) -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/wdf_scattering.o obj/triode_solver.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/kiss_fft.o obj/kiss_fftr.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/wdf_scattering.o: src/wdf_scattering.cpp src/wdf_triode.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/triode_solver.o: src/triode_solver.cpp src/wdf_triode.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/wdf_triode.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/kiss_fft.o: $(KISSFFT_DIR)/kiss_fft.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/kiss_fftr.o: $(KISSFFT_DIR)/kiss_fftr.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --export=memory \
		--allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/wdf_exn_rt.wasm: src/wdf_exn_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/wdf_exn_rt.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/wdf_exn_rt.wasm env \
		--enable-memory64 --enable-exception-handling --enable-gc \
		--enable-reference-types --enable-tail-call --enable-simd \
		--enable-relaxed-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue \
		--enable-extended-const --enable-mutable-globals -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
