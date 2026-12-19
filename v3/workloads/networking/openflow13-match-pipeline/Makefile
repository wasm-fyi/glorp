LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -Os
CFLAGS := --target=wasm64 -Os -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -nostdlib -fno-builtin -DGLORP_HEAP_BYTES=2097152u \
          -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/of13_types.d src/oxm_parser.d src/pipeline.d src/corpus.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/of13_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

$(TARGET): obj/of13_d.o obj/glorp_shim.o obj/xxhash.o Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all obj/of13_d.o obj/glorp_shim.o obj/xxhash.o -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
