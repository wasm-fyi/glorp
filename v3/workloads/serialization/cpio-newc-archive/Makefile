CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
ZLIB_DIR := ../../../../vendor/zlib

CFLAGS := --target=wasm32 -O3 -flto -mtail-call -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mextended-const -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -DZ_SOLO -DSTDC \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(ZLIB_DIR)

ZLIB_SRCS := $(ZLIB_DIR)/adler32.c $(ZLIB_DIR)/compress.c $(ZLIB_DIR)/crc32.c \
	$(ZLIB_DIR)/deflate.c $(ZLIB_DIR)/inffast.c $(ZLIB_DIR)/inflate.c \
	$(ZLIB_DIR)/inftrees.c $(ZLIB_DIR)/trees.c $(ZLIB_DIR)/uncompr.c \
	$(ZLIB_DIR)/zutil.c

OBJS := obj/glorp_shim.o obj/cpio.o obj/main.o \
	obj/adler32.o obj/crc32.o obj/deflate.o obj/inffast.o \
	obj/inflate.o obj/inftrees.o obj/trees.o obj/zutil.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cpio.o: src/cpio.c src/cpio.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/cpio.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/%.o: $(ZLIB_DIR)/%.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-deprecated-non-prototype -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--lto-O3 --gc-sections --strip-all $(OBJS) -o $@

obj/cpio_multimem.wasm: src/cpio_multimem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/cpio_multimem.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/cpio_multimem.wasm env -o $@
	$(WASM_TOOLS) validate --features=wasm3 $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
