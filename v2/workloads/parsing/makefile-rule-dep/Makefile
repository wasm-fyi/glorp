NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

CFLAGS := --target=wasm32 -O3 \
	-mreference-types -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=262144 \
	-I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

SRCS := src/panicoverride.nim src/makefile_model.nim src/makefile_parser.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/mk_rt.c Makefile
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/mk_rt.c ../../../../shared/wasm_shim/glorp_shim.c
	$(LD) --no-entry --export=benchmark -z stack-size=262144 --gc-sections --strip-all *.o -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
