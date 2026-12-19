WASM_TOOLS := wasm-tools
WASM_OPT := wasm-opt
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.wat
	$(WASM_TOOLS) parse src/main.wat -o out.raw.wasm
	$(WASM_OPT) --mvp-features --enable-sign-ext --enable-nontrapping-float-to-int -O2 out.raw.wasm -o $(TARGET)
	rm -f out.raw.wasm

clean:
	rm -f $(TARGET) out.raw.wasm
