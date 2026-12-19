CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL

CFLAGS := --target=wasm32 -Os -msign-ext -mnontrapping-fptoint -mbulk-memory \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/ir.o \
	obj/inliner.o \
	obj/corpus.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ir.o: src/ir.c src/ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/inliner.o: src/inliner.c src/inliner.h src/ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.c src/ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/ir.h src/inliner.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-sign-ext --enable-nontrapping-float-to-int --enable-bulk-memory \
		--enable-multivalue --enable-reference-types --enable-mutable-globals \
		-Os $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
