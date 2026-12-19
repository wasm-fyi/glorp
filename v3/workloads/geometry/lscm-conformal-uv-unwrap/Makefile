WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat Makefile
	$(WASM_TOOLS) parse src/main.wat -o $@
	$(WASM_OPT) -O3 \
		--enable-gc \
		--enable-reference-types \
		--enable-simd \
		--enable-relaxed-simd \
		--enable-multivalue \
		--enable-bulk-memory \
		--enable-sign-ext \
		--enable-nontrapping-float-to-int \
		--enable-mutable-globals \
		--enable-tail-call \
		--enable-extended-const \
		$@ -o $@
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -f out.wasm
