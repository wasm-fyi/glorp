TARGET := out.wasm
SRC := src/main.wat

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRC) Makefile
	wasm-tools parse $(SRC) -o out.raw.wasm
	wasm-opt -O3 --strip-debug --enable-simd --enable-bulk-memory --enable-sign-ext --enable-reference-types --enable-multivalue out.raw.wasm -o $(TARGET)
	rm -f out.raw.wasm

clean:
	rm -f out.raw.wasm $(TARGET)
