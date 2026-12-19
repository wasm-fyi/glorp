CC := /opt/homebrew/opt/llvm/bin/clang

CFLAGS := --target=wasm32 -O2 -std=c11 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib \
          -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR \
          -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
          -Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
          -I../../../../vendor/stb -I../../../../vendor/xxHash \
          -Wall -Wextra -Werror

SHIM_FLAGS := --target=wasm32 -O2 -std=c11 -msimd128 -mrelaxed-simd -mbulk-memory \
              -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib \
              -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR \
              -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
              -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
              -I../../../../vendor/xxHash

LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

SHIM_OBJS := glorp_shim.o glorp_math_fmt.o xxhash.o
APP_OBJS := pyramid.o llf.o main.o

.PHONY: all clean

all: out.wasm

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(SHIM_FLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(SHIM_FLAGS) -c $< -o $@

xxhash.o: ../../../../vendor/xxHash/xxhash.c
	$(CC) $(SHIM_FLAGS) -Wno-unused-parameter -c $< -o $@

%.o: src/%.c src/llf.h
	$(CC) $(CFLAGS) -c $< -o $@

out.wasm: $(SHIM_OBJS) $(APP_OBJS)
	$(CC) $(SHIM_FLAGS) $(LDFLAGS) $(SHIM_OBJS) $(APP_OBJS) -o $@
	rm -f $(SHIM_OBJS) $(APP_OBJS)

clean:
	rm -f $(SHIM_OBJS) $(APP_OBJS) out.wasm
