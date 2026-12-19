LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+simd128,+multivalue,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib

SRCS := src/math_pure.d src/mesh_2d.d src/fem_assemble.d src/pcg_solver.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/bench.o: $(SRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(SRCS)

obj/wasm_rt.o: src/wasm_rt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/d_part.wasm: obj/bench.o obj/wasm_rt.o Makefile
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all -o $@ obj/bench.o obj/wasm_rt.o

obj/fem_slab.wasm: src/fem_slab.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/d_part.wasm obj/fem_slab.wasm Makefile
	$(WASM_MERGE) --all-features obj/d_part.wasm main obj/fem_slab.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
