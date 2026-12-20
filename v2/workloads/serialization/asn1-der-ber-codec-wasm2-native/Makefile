CLANG := /opt/homebrew/opt/llvm/bin/clang
WASM_LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n 1)

.PHONY: all clean

all: out.wasm

out.wasm: src/main.nim src/arena.nim src/oid_time.nim src/codec.nim src/x509_corpus.nim src/panicoverride.nim
	nim c --cpu:wasm32 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	$(CLANG) --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -flto -mcpu=mvp -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include -c .nimcache/*.c ../../../../shared/wasm_shim/glorp_shim.c
	$(WASM_LD) --no-entry --export=benchmark --gc-sections --strip-all *.o -o $@
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -O3 $@ -o $@
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o out.wasm
