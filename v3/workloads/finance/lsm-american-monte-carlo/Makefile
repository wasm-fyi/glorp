CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
	-msign-ext -mnontrapping-fptoint -mextended-const -mmultivalue \
	-mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=12582912u -DXXH_NO_STDLIB -DXXH_NO_STREAM \
	-DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON) -std=c11

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/rng_paths.o \
	obj/qr_laguerre.o \
	obj/lsm_pricer.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c $(XXH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/rng_paths.o: src/rng_paths.cpp src/lsm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/qr_laguerre.o: src/qr_laguerre.cpp src/lsm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/lsm_pricer.o: src/lsm_pricer.cpp src/lsm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/lsm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--export=cpp_qr_factor_step --export=cpp_ridge_fallback \
		--gc-sections --strip-all $(OBJS) -o $@

obj/qr_guard.wasm: src/qr_guard.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/qr_guard.wasm Makefile
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-exception-handling \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-multivalue --enable-reference-types \
		--enable-mutable-globals \
		obj/cpp_part.wasm env obj/qr_guard.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
