ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:"simd128,bulk-memory,sign-ext,nontrapping-fptoint" -lto:thin -extra-linker-flags:"--export=benchmark -mllvm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint" -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/opcodes.odin src/scriptnum.odin src/crypto.odin src/vm.odin src/corpus.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
