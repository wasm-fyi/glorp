ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:"simd128,bulk-memory,sign-ext,nontrapping-fptoint,multivalue,reference-types" -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/ir.odin src/egraph.odin src/rules.odin src/elaborate.odin src/corpus.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
