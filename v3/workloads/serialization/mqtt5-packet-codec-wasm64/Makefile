C3C := c3c
LLC := /opt/homebrew/opt/llvm/bin/llc
WASM_LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -Os
LLCFLAGS := -O2 -mtriple=wasm64-unknown-unknown -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint -filetype=obj
SRCS := src/mem.c3 src/vbi.c3 src/props.c3 src/packets.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm64/*.ll -o llvm/out.o
	$(WASM_LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) llvm/out.o
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
