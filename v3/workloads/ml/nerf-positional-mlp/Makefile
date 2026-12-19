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
	-DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/encoding.o obj/mlp.o obj/raymarch.o obj/main.o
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

obj/encoding.o: src/encoding.cpp src/nerf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/mlp.o: src/mlp.cpp src/nerf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/raymarch.o: src/raymarch.cpp src/nerf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/nerf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=nerf_eval_ray_kernel \
		--export=memory --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/nerf_exn.wasm: src/nerf_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/nerf_exn.wasm Makefile
	$(WASM_MERGE) obj/core.wasm env obj/nerf_exn.wasm env \
		--enable-tail-call --enable-exception-handling --enable-reference-types \
		--enable-relaxed-simd --enable-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue --enable-extended-const \
		--enable-mutable-globals -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
