ODIN := odin
OFLAGS := -target:freestanding_wasm32 -o:size -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/rice.odin
	$(ODIN) build src $(OFLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
