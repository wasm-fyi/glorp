ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:size -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/slip.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
