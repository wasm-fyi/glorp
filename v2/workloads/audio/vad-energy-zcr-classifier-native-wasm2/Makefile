ODIN := odin
OFLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:size -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/vad.odin Makefile
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(OFLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
