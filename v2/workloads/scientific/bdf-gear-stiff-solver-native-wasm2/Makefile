ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/types.odin src/math_wasm.odin src/linalg.odin src/nordsieck.odin src/chem_systems.odin src/bdf_solver.odin src/main.odin
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
