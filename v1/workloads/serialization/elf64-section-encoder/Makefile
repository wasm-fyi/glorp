ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/elf64.odin src/strtab.odin src/builder.odin src/main.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET)
