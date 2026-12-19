ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-bounds-check -disable-assert -no-entry-point
SRCS := src/map.odin src/heap.odin src/cluster.odin src/hpastar.odin src/main.odin
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --enable-sign-ext --enable-bulk-memory --enable-bulk-memory-opt --enable-nontrapping-float-to-int --signext-lowering --llvm-memory-copy-fill-lowering --llvm-nontrapping-fptoint-lowering $(TARGET) -o $(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-bulk-memory-opt --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
