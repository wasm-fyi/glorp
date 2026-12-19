.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	wasm-tools parse src/main.wat -o tmp.wasm
	wasm-opt -O3 --enable-tail-call --enable-reference-types --enable-gc --enable-multivalue tmp.wasm -o $@
	rm -f tmp.wasm
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm tmp.wasm
