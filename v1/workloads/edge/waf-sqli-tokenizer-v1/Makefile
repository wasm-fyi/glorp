CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM

CFLAGS := --target=wasm32 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror $(INCLUDES) $(DEFINES)
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm
OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/sqli_keywords.o obj/sqli_lexer.o obj/sqli_fold.o obj/sqli_trie.o obj/main.o

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sqli_keywords.o: src/sqli_keywords.c src/sqli_keywords.h src/sqli_tokens.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sqli_lexer.o: src/sqli_lexer.c src/sqli_lexer.h src/sqli_keywords.h src/sqli_tokens.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sqli_fold.o: src/sqli_fold.c src/sqli_fold.h src/sqli_lexer.h src/sqli_tokens.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sqli_trie.o: src/sqli_trie.c src/sqli_trie.h src/sqli_tokens.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/sqli_trie.h src/sqli_fold.h src/sqli_lexer.h src/sqli_tokens.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
