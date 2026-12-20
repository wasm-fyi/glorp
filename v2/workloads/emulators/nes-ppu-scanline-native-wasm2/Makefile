ODIN := odin
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/ppu.odin src/scanline.odin src/scene.odin Makefile
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-entry-point -out:$(TARGET)

clean:
	rm -f $(TARGET)
