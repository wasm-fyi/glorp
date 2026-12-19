ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint,reference-types -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/sha3.odin src/ntt.odin src/poly.odin src/mlkem.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
