NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/main.nim src/dict.nim src/index.nim src/query_engine.nim src/dataset.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --noMain --compileOnly --nimcache:.nimcache -d:danger src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/wasm_rt.c
	$(LD) $(LDFLAGS) *.o -o $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
