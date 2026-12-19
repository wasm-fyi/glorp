ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:"simd128,bulk-memory,sign-ext,nontrapping-fptoint,multivalue,reference-types" -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/unfold.odin src/rrule.odin src/ical.odin src/corpus.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
