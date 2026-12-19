CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
LZ4_DIR := ../../../../vendor/lz4/lib
XXH_DIR := ../../../../vendor/xxHash
STB_DIR := ../../../../vendor/stb

CFLAGS := --target=wasm32 -O2 -std=c11 -fno-builtin -nostdlib \
          -msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -DGLORP_HEAP_BYTES=8388608u -DLZ4_HEAPMODE=1 -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(LZ4_DIR) -I$(XXH_DIR) -I$(STB_DIR)

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/lz4.o obj/xxhash.o \
          obj/backing_store.o obj/cache_indirection.o obj/feedback_sim.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/lz4.o: $(LZ4_DIR)/lz4.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/backing_store.o: src/backing_store.c src/svt.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -Wno-unused-function -c $< -o $@

obj/cache_indirection.o: src/cache_indirection.c src/svt.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/feedback_sim.o: src/feedback_sim.c src/svt.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/svt.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/svt_mem.wasm: src/svt_mem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/svt_mem.wasm Makefile
	$(WASM_MERGE) --enable-multimemory --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		--enable-extended-const \
		obj/c_part.wasm env obj/svt_mem.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
