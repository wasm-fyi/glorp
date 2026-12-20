ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/math.odin src/sh.odin src/delaunay.odin src/walk.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
