ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:"simd128,bulk-memory,sign-ext,nontrapping-fptoint,reference-types,multivalue" -lto:thin -extra-linker-flags:"--export=benchmark" -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/types.odin src/lattice.odin src/dataflow.odin src/drop_elab.odin src/corpus.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
