ODIN := odin
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/ppu.odin src/scanline.odin src/scene.odin Makefile
	$(ODIN) build src -target:freestanding_wasm32 -microarch:mvp -o:speed -no-entry-point -out:$(TARGET)

clean:
	rm -f $(TARGET)
