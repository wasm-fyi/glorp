ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:"simd128,bulk-memory,sign-ext,nontrapping-fptoint,multivalue,reference-types" -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/simd_ops.odin src/qz_pencil.odin src/schur_reorder.odin src/dare.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
