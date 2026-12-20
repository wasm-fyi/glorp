LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/types.d src/jacobi_eig.d src/subspace.d src/main.d
OBJS  := obj/subspace_d.o obj/wasm_rt.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/subspace_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/wasm_rt.o: src/wasm_rt.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	wasm-tools validate --features=wasm3 $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
