ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/types.odin src/sort.odin src/window.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	wasm-opt --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -O2 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
