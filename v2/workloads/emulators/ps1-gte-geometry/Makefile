WASM_TOOLS := wasm-tools
SRC := src/main.wat
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRC)
	$(WASM_TOOLS) parse $(SRC) -o $(TARGET)

clean:
	rm -f $(TARGET)
