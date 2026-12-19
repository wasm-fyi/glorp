.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	wasm-tools parse src/main.wat -o $@
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm
