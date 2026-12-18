ODIN := odin
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/stopwords.odin src/trie.odin Makefile
	$(ODIN) build src -target:freestanding_wasm32 -microarch:mvp -o:size -no-entry-point -out:$(TARGET)

clean:
	rm -f $(TARGET)
