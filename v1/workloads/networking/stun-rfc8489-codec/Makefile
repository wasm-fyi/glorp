NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O2 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/main.nim src/stun_types.nim src/crypto_crc.nim src/stun_codec.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --noMain --compileOnly --nimcache:.nimcache -d:release -d:noSignalHandler src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/wasm_rt.c
	$(LD) $(LDFLAGS) *.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
