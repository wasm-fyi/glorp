NIM := nim
CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=262144 \
	-Isrc -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

NIM_SRCS := src/panicoverride.nim src/bytecode.nim src/programs.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(NIM_SRCS) src/trampoline.h src/trampoline.c
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --checks:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	for f in .nimcache/*.c src/trampoline.c ../../../../shared/wasm_shim/glorp_shim.c; do \
		base=$$(basename $$f .c); \
		$(CC) $(CFLAGS) -c $$f -o obj/$$base.o; \
	done
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all obj/*.o -o $(TARGET)
	rm -rf .nimcache obj

clean:
	rm -rf .nimcache obj $(TARGET) *.o
