WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat Makefile
	$(WASM_TOOLS) parse src/main.wat -o out.raw.wasm
	$(WASM_OPT) -O3 \
		--enable-simd \
		--enable-bulk-memory \
		--enable-nontrapping-float-to-int \
		--enable-sign-ext \
		--enable-mutable-globals \
		--enable-multivalue \
		--enable-reference-types \
		out.raw.wasm -o $@
	rm -f out.raw.wasm
	$(WASM_TOOLS) validate --features=wasm2 $@

clean:
	rm -f out.raw.wasm out.wasm
