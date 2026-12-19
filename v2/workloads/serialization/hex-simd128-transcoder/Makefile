WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt

.PHONY: all clean

all: out.wasm

out.wasm: src/main.wat Makefile
	$(WASM_TOOLS) parse src/main.wat -o out.raw.wasm
	$(WASM_TOOLS) strip out.raw.wasm -o out.raw.wasm
	$(WASM_OPT) -Os --enable-simd --disable-relaxed-simd --disable-tail-call --disable-memory64 --disable-gc --disable-exception-handling --disable-multimemory --disable-extended-const out.raw.wasm -o $@
	rm -f out.raw.wasm

clean:
	rm -f out.wasm out.raw.wasm
