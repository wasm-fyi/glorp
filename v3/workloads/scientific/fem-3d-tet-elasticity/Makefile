LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+simd128,+multivalue,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib

SRCS := src/math_pure.d src/tet_mesh.d src/elasticity_bsr.d src/ic0_pcg.d src/stress_post.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/bench.o: $(SRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(SRCS)

obj/wasm_rt.o: src/wasm_rt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): obj/bench.o obj/wasm_rt.o Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $@ obj/bench.o obj/wasm_rt.o
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
