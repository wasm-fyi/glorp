.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	wasm-tools parse src/main.wat -o out.wasm

clean:
	rm -f out.wasm
