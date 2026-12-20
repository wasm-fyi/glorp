C3C := c3c
LLC := /opt/homebrew/opt/llvm/bin/llc
LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
LLCFLAGS := -mtriple=wasm64 -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+reference-types,+multivalue,+mutable-globals -O3 -filetype=obj
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all
SRCS := src/nvme_types.c3 src/dma_prp.c3 src/controller.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm64/*.ll -o obj/out.o
	$(LD) -mwasm64 $(LDFLAGS) obj/out.o -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
