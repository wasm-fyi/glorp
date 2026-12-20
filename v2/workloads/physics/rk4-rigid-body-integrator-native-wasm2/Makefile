ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/math_f64.odin src/rigid_rk4.odin src/main.odin
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -Os $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
