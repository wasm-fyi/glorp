CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mreference-types -mmultivalue -mmutable-globals -nostdlib \
                -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR \
                -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
                -Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/stb -I../../../../vendor/xxHash

CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror

SHIM_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
CXX_OBJS := obj/weights.o obj/conv_simd.o obj/pixel_shuffle.o obj/main.o

.PHONY: all clean

all: out.wasm

obj:
	mkdir -p obj

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: ../../../../vendor/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/%.o: src/%.cpp src/espcn.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(SHIM_OBJS) $(CXX_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(SHIM_OBJS) $(CXX_OBJS) -o $@

obj/espcn_exn.wasm: src/espcn_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

out.wasm: obj/core.wasm obj/espcn_exn.wasm Makefile
	$(WASM_MERGE) --enable-exception-handling --enable-relaxed-simd --enable-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-reference-types --enable-multivalue \
		--enable-mutable-globals \
		obj/core.wasm main obj/espcn_exn.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj out.wasm
