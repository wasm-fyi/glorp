WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat Makefile
	$(WASM_TOOLS) parse src/main.wat -o raw.wasm
	$(WASM_OPT) -O3 --enable-simd --enable-bulk-memory --enable-reference-types --enable-multivalue --enable-sign-ext --enable-nontrapping-float-to-int raw.wasm -o $@
	rm -f raw.wasm

clean:
	rm -f out.wasm raw.wasm
