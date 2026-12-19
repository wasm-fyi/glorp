CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft
STB_DIR := ../../../../vendor/stb
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -fno-builtin -nostdlib -Wall -Wextra -DNDEBUG \
                -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR) -I$(STB_DIR) -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/spectral_transform.o obj/timestepper.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/kiss_fft.o obj/kiss_fftr.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/spectral_transform.o: src/spectral_transform.cpp src/rossby.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/timestepper.o: src/timestepper.cpp src/rossby.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/rossby.hpp | obj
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
	$(CXX) --target=wasm32 -flto -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory \
		-Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/rossby_mm.wasm: src/rossby_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/rossby_mm.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/rossby_mm.wasm env \
		--enable-multimemory --enable-relaxed-simd --enable-simd \
		--enable-tail-call --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		--enable-multivalue --enable-mutable-globals --enable-reference-types -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
