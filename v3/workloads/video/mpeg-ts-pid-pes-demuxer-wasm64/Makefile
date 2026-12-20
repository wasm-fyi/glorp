C3C := c3c
LLC := /opt/homebrew/opt/llvm/bin/llc
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
LLCFLAGS := -mtriple=wasm64-unknown-unknown -O3 -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-mutable-globals,-nontrapping-fptoint,-reference-types,-multivalue -filetype=obj
SRCS := src/mem.c3 src/ts_sync.c3 src/psi.c3 src/pes.c3 src/mux_gen.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm64/mem.ll -o obj/mem.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all obj/mem.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
