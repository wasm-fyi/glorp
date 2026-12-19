ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/math3d.odin src/fb.odin src/raster.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
