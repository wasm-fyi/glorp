WAT2WASM := wat2wasm
WASM_OPT := wasm-opt
WASM_TOOLS := wasm-tools

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	$(WAT2WASM) src/main.wat -o $@
	$(WASM_OPT) --mvp-features \
		--disable-sign-ext \
		--disable-bulk-memory \
		--disable-nontrapping-float-to-int \
		--disable-mutable-globals \
		--disable-multivalue \
		--disable-simd \
		--disable-reference-types \
		-O3 $@ -o $@
	$(WASM_TOOLS) validate --features=wasm1 $@

clean:
	rm -f out.wasm
