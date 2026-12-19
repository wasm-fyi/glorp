CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
          -msign-ext -mnontrapping-fptoint -mtail-call -nostdlib \
          -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
          -I../../../../vendor/stb -I../../../../vendor/xxHash \
          -Wall -Wextra -Wno-unused-function -Wno-unused-parameter
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark

SHIM_SRCS := ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
SRCS := src/rct_squeeze.c src/ma_tree.c src/rans_alias.c src/main.c $(SHIM_SRCS)

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/jxl_modular.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $@

clean:
	rm -f out.wasm *.o
