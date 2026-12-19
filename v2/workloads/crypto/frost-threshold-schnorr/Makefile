NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O2 -mnontrapping-fptoint -mreference-types -mbulk-memory -msign-ext -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=65536 \
	-Isrc -I"$(NIM_LIB)" -I../../../../vendor/monocypher/src -I../../../../vendor/monocypher/src/optional \
	-I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.nim src/ristretto.nim src/frost.nim src/panicoverride.nim
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c \
		../../../../vendor/monocypher/src/monocypher.c \
		../../../../vendor/monocypher/src/optional/monocypher-ed25519.c \
		../../../../shared/wasm_shim/glorp_shim.c \
		../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
