ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:"simd128,bulk-memory,sign-ext,nontrapping-fptoint,multivalue,reference-types" -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/types.odin src/pyramid.odin src/fast_harris.odin src/rbrief.odin src/main.odin Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
