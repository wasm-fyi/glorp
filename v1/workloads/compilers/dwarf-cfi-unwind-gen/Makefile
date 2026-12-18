WASM_TOOLS := wasm-tools
WASM_OPT   := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	$(WASM_TOOLS) parse src/main.wat -o $@
	$(WASM_OPT) --mvp-features -Oz --strip-debug $@ -o $@
	$(WASM_TOOLS) validate --features=wasm1 $@

clean:
	rm -f out.wasm
