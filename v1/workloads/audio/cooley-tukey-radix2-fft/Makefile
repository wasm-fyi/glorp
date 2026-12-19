WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	$(WASM_TOOLS) parse src/main.wat -o $@
	$(WASM_OPT) --mvp-features \
		--disable-sign-ext \
		--disable-bulk-memory \
		--disable-nontrapping-float-to-int \
		--disable-mutable-globals \
		--disable-multivalue \
		--disable-simd \
		--disable-reference-types \
		-O2 $@ -o $@
	$(WASM_TOOLS) validate --features=wasm1 $@

clean:
	rm -f out.wasm
