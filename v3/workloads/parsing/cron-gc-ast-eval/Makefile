ASC := asc
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
WASM_OPT := wasm-opt

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/core.wasm: src/index.ts src/calendar.ts src/abort.ts asconfig.json | obj
	$(ASC) src/index.ts --config asconfig.json --target release --use abort=src/abort/abort

obj/pred_gc_rt.wasm: src/pred_gc_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/pred_gc_rt.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue \
		obj/core.wasm env obj/pred_gc_rt.wasm env -o $(TARGET)
	$(WASM_OPT) --enable-gc --enable-reference-types --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue -Os $(TARGET) -o $(TARGET)
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
