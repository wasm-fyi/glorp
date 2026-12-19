TARGET := out.wasm
SRC := src/main.wat

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRC) Makefile
	wasm-tools parse $(SRC) -o $(TARGET)

clean:
	rm -f $(TARGET)
