ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:size -no-bounds-check -disable-assert -no-entry-point
WOPT_FLAGS := --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int -Oz
TARGET := out.wasm
SRCS := src/lexer.odin src/ast.odin src/parser.odin src/specificity.odin src/matcher.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) $(WOPT_FLAGS) $(TARGET) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
