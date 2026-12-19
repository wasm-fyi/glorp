CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib \
	-I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

SRCS := src/gammatone.c src/main.c \
	../../../../shared/wasm_shim/glorp_shim.c \
	../../../../shared/wasm_shim/glorp_math_fmt.c
HDRS := src/gammatone.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm *.o
