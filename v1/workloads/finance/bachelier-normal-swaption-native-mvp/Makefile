ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:aggressive -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/norm_simd.odin src/bachelier.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
