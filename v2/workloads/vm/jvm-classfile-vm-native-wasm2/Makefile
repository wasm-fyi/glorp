ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:speed -no-bounds-check -disable-assert -no-entry-point
WOPT_FLAGS := --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -O3
TARGET := out.wasm
SRCS := src/classfile.odin src/heap.odin src/vtable.odin src/interp.odin src/classwriter.odin src/programs.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) $(WOPT_FLAGS) $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
