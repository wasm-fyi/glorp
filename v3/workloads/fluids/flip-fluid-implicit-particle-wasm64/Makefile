C3C := c3c
LLC := /opt/homebrew/opt/llvm/bin/llc
LD  := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
LLCFLAGS := -mtriple=wasm64 -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+reference-types,+multivalue,+mutable-globals -O3 -filetype=obj
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := \
	src/types.c3 \
	src/math_simd.c3 \
	src/mac_grid.c3 \
	src/pressure.c3 \
	src/particles.c3 \
	src/scenes.c3 \
	src/main.c3

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(SRCS)
	$(LLC) $(LLCFLAGS) llvm/wasm64/*.ll -o obj/out.o
	$(LD) -mwasm64 $(LDFLAGS) obj/out.o -o $(TARGET)
	$(WASM_OPT) --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-reference-types \
		--enable-multivalue --enable-mutable-globals -O3 --converge $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
