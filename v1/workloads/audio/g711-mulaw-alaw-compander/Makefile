C3C := c3c
LLC := /opt/homebrew/opt/llvm/bin/llc
WASMLD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Os
LLCFLAGS := -mtriple=wasm32-unknown-unknown -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-mutable-globals,-nontrapping-fptoint,-reference-types,-multivalue -filetype=obj
SRCS := src/g711.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm bench.o
	$(C3C) $(C3FLAGS) $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm32/*.ll -o bench.o
	$(WASMLD) --no-entry --export=benchmark --gc-sections --strip-all bench.o -o $(TARGET)
	rm -rf obj llvm bench.o

clean:
	rm -rf $(TARGET) obj llvm bench.o
