WASM_OPT_FLAGS := --enable-exception-handling --enable-bulk-memory --enable-sign-ext \
                  --enable-nontrapping-float-to-int --enable-multivalue \
                  --enable-mutable-globals --enable-reference-types -O2

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat Makefile
	wasm-tools parse src/main.wat -o out.raw.wasm
	wasm-opt $(WASM_OPT_FLAGS) out.raw.wasm -o $@
	rm -f out.raw.wasm
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm out.raw.wasm
