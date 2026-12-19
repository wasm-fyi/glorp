WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat Makefile
	$(WASM_TOOLS) parse src/main.wat -o out.raw.wasm
	$(WASM_OPT) -O3 --all-features out.raw.wasm -o $@
	rm -f out.raw.wasm
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -f out.wasm out.raw.wasm
