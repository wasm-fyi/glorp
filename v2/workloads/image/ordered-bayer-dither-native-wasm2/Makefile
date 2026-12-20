ODIN := odin
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/bayer.odin Makefile
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:size -no-entry-point -out:$(TARGET)

clean:
	rm -f $(TARGET)
