.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	wasm-tools parse src/main.wat -o out.wasm
	wasm-tools validate --features=wasm3 out.wasm

clean:
	rm -f out.wasm
