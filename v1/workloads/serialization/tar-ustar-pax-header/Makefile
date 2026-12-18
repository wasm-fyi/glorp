CLANG := /opt/homebrew/opt/llvm/bin/clang
WASM_LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n 1)

.PHONY: all clean

all: out.wasm

out.wasm: src/main.nim src/ustar.nim src/pax.nim src/panicoverride.nim
	nim c --cpu:wasm32 --os:standalone --mm:none --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	$(CLANG) --target=wasm32 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -mno-mutable-globals -mno-reference-types -mno-multivalue -fno-builtin -nostdlib -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include -c .nimcache/*.c ../../../../shared/wasm_shim/glorp_shim.c
	$(WASM_LD) --no-entry --export=benchmark --gc-sections --strip-all *.o -o $@
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $@ -o $@
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o out.wasm
