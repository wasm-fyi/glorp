.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	wasm-tools parse src/main.wat -o out.raw.wasm
	wasm-opt -O3 --enable-tail-call out.raw.wasm -o $@
	rm -f out.raw.wasm
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm out.raw.wasm
