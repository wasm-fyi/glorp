ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/math_util.odin src/schur.odin src/krylov_schur.odin src/suite.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
