WASM_TOOLS ?= wasm-tools

all: out.wasm

out.wasm: src/main.wat
	$(WASM_TOOLS) parse src/main.wat -o out.wasm
	$(WASM_TOOLS) validate --features=wasm3 out.wasm

clean:
	rm -f out.wasm

.PHONY: all clean
