C3C := c3c
LLC := /opt/homebrew/opt/llvm/bin/llc
LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -Os
LLCFLAGS := -mtriple=wasm64 -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint -O2 -filetype=obj
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/mem.c3 src/bitstream.c3 src/gorilla.c3 src/series_gen.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm bench.o
	$(C3C) $(C3FLAGS) $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm64/*.ll -o bench.o
	$(LD) -mwasm64 $(LDFLAGS) bench.o -o $(TARGET)
	rm -rf obj llvm bench.o

clean:
	rm -rf $(TARGET) obj llvm bench.o
