LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
BLAKE3_DIR := ../../../../vendor/BLAKE3/c

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=16777216u \
          -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
          -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0 \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(BLAKE3_DIR)

DSRCS := src/types.d src/local_lu.d src/mesh.d src/coarse_grid.d src/schwarz.d src/main.d
OBJS  := obj/schwarz_d.o obj/wasm_rt.o obj/glorp_shim.o obj/glorp_math_fmt.o \
         obj/blake3.o obj/blake3_dispatch.o obj/blake3_portable.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/schwarz_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/wasm_rt.o: src/wasm_rt.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/blake3.o: $(BLAKE3_DIR)/blake3.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_dispatch.o: $(BLAKE3_DIR)/blake3_dispatch.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/blake3_portable.o: $(BLAKE3_DIR)/blake3_portable.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	wasm-tools validate --features=wasm3 $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
