.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	wasm-tools parse src/main.wat -o out.raw.wasm
	wasm-opt -O2 --enable-simd --enable-relaxed-simd --enable-extended-const --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types out.raw.wasm -o $@
	rm -f out.raw.wasm
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm out.raw.wasm
