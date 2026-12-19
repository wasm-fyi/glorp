LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS  := src/main.d
OBJS   := obj/ruiz_d.o obj/wasm_rt.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/ruiz_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/wasm_rt.o: src/wasm_rt.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/ruiz_mm.wasm: src/ruiz_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/ruiz_mm.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/ruiz_mm.wasm env -o $@
	wasm-tools validate --features=wasm3 $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
