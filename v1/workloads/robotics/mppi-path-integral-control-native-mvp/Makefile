ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:size -no-bounds-check -no-entry-point
TARGET := out.wasm
SRCS := src/math_simd.odin src/mppi.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
