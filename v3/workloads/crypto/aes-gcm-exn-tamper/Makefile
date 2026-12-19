WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat
	$(WASM_TOOLS) parse src/main.wat -o $@
	$(WASM_OPT) \
		--enable-gc \
		--enable-reference-types \
		--enable-exception-handling \
		--enable-multivalue \
		--enable-bulk-memory \
		--enable-sign-ext \
		--enable-nontrapping-float-to-int \
		--enable-mutable-globals \
		-O2 $@ -o $@
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -f out.wasm
