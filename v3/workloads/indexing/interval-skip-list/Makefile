CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
          -mextended-const -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/xxhash.o obj/interval_skiplist.o obj/simd_scan.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/interval_skiplist.o: src/interval_skiplist.c src/interval_skiplist.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/simd_scan.o: src/simd_scan.c src/interval_skiplist.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/interval_skiplist.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/isl_exn.wasm: src/isl_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/isl_exn.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/isl_exn.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
