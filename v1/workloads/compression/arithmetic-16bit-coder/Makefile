ODIN := odin
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/arith_coder.odin src/fenwick.odin src/bitio.odin src/corpus.odin
	$(ODIN) build src -target:freestanding_wasm32 -o:size -no-entry-point -out:$(TARGET)

clean:
	rm -f $(TARGET)
