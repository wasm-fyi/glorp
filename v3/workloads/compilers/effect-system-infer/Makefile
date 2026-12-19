CC := /opt/homebrew/opt/llvm@18/bin/clang
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
CJSON_DIR := ../../../../vendor/cJSON

CFLAGS := --target=wasm32 -O3 -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(CJSON_DIR)

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/cJSON.o \
          obj/parser.o obj/infer.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cJSON.o: $(CJSON_DIR)/cJSON.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/parser.o: src/parser.c src/effects.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/infer.o: src/infer.c src/effects.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/effects.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/gc_unify.wasm: src/gc_unify.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/gc_unify.wasm
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-multivalue --enable-tail-call --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		obj/c_part.wasm env obj/gc_unify.wasm env -o $@

clean:
	rm -rf obj $(TARGET)
