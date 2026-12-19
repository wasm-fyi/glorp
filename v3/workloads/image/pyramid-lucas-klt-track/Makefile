CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

COMMON_FLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const -mtail-call -nostdlib \
                -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR \
                -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
                -Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/stb -I../../../../vendor/xxHash

CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

SHIM_OBJS := glorp_shim.o glorp_math_fmt.o xxhash.o
CXX_OBJS := pyramid.o shi_tomasi.o lk_tracker.o affine_ransac.o main.o

.PHONY: all clean

all: out.wasm

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: ../../../../vendor/xxHash/xxhash.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

%.o: src/%.cpp src/klt.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

out.wasm: $(SHIM_OBJS) $(CXX_OBJS)
	$(CXX) $(COMMON_FLAGS) $(LDFLAGS) $(SHIM_OBJS) $(CXX_OBJS) -o $@
	rm -f $(SHIM_OBJS) $(CXX_OBJS)

clean:
	rm -f $(SHIM_OBJS) $(CXX_OBJS) out.wasm
