CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

COMMON_FLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -nostdlib \
                -Isrc -I../../../../shared/wasm_shim \
                -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/stb \
                -I../../../../vendor/xxHash \
                -DXXH_NO_XXH3 \
                -DGLORP_HEAP_BYTES=4194304u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := -Wl,--no-entry -Wl,--export-dynamic -Wl,--export=benchmark \
            -Wl,--strip-all -Wl,-z,stack-size=262144

OBJS := path_raster.o atlas_cache.o tile_compositor.o scene.o main.o \
        glorp_shim.o glorp_math_fmt.o xxhash.o

.PHONY: all clean

all: out.wasm

path_raster.o: src/path_raster.cpp src/graphite.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

atlas_cache.o: src/atlas_cache.cpp src/graphite.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

tile_compositor.o: src/tile_compositor.cpp src/graphite.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

scene.o: src/scene.cpp src/graphite.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/graphite.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: ../../../../vendor/xxHash/xxhash.c
	$(CC) $(CFLAGS) -c $< -o $@

core.wasm: $(OBJS)
	$(CXX) --target=wasm32 -nostdlib $(LDFLAGS) $(OBJS) -o $@

atlas_slabs.wasm: src/atlas_slabs.wat
	wasm-tools parse src/atlas_slabs.wat -o $@

out.wasm: core.wasm atlas_slabs.wasm
	wasm-merge core.wasm main atlas_slabs.wasm atlas_slabs \
		--enable-multimemory --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-reference-types --enable-multivalue \
		--enable-mutable-globals -o $@
	rm -f $(OBJS) core.wasm atlas_slabs.wasm
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f $(OBJS) core.wasm atlas_slabs.wasm out.wasm
