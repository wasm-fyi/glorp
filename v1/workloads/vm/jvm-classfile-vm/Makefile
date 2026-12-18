ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-bounds-check -disable-assert -no-entry-point
WOPT_FLAGS := --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3
TARGET := out.wasm
SRCS := src/classfile.odin src/heap.odin src/vtable.odin src/interp.odin src/classwriter.odin src/programs.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) $(WOPT_FLAGS) $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
