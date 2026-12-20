ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/cfg.odin src/stackifier.odin src/wasm_emit.odin src/interpreter.odin src/main.odin
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
