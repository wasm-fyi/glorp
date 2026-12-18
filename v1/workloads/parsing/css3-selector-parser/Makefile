ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:size -no-bounds-check -disable-assert -no-entry-point
WOPT_FLAGS := --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Oz
TARGET := out.wasm
SRCS := src/lexer.odin src/ast.odin src/parser.odin src/specificity.odin src/matcher.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) $(WOPT_FLAGS) $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
