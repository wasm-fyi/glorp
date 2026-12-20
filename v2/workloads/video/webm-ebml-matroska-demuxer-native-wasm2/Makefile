ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:aggressive -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/ebml.odin src/matroska.odin src/mux_fixture.odin src/main.odin
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
