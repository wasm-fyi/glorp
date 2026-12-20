ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/math_compat.odin src/lexer.odin src/arc.odin src/parser.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
