WASM_TOOLS := wasm-tools

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	$(WASM_TOOLS) parse src/main.wat -o $@
	$(WASM_TOOLS) validate --features=wasm2 $@

clean:
	rm -f out.wasm
