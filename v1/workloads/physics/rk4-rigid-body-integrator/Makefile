ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/math_f64.odin src/rigid_rk4.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
