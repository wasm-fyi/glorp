NIM := nim
CC := /opt/homebrew/opt/llvm@18/bin/clang
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim/include
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.nim src/intern.nim src/ast.nim src/reader.nim src/corpus.nim src/panicoverride.nim src/wasm_rt.c Makefile
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	$(CC) $(CFLAGS) $(LDFLAGS) .nimcache/*.c src/wasm_rt.c -o $(TARGET)
	rm -rf .nimcache

clean:
	rm -rf .nimcache $(TARGET)
