NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -mno-mutable-globals -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/main.nim src/mirtich.nim src/mesh_gen.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c Makefile
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --noMain --compileOnly --nimcache:.nimcache -d:danger --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) $(LDFLAGS) *.o -o $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
