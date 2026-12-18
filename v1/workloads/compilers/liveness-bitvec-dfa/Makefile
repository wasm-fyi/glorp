ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/bitvec.odin src/cfg.odin src/dfa.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
