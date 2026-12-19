CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_INLINE_ALL

COMMON_FLAGS := --target=wasm32 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
SRC_CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Werror -Wno-unused-parameter
SHIM_CFLAGS  := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/sais.o \
	obj/lcp.o \
	obj/repeats.o \
	obj/corpus.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(SHIM_CFLAGS) -c $< -o $@

obj/sais.o: src/sais.c src/sais.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/lcp.o: src/lcp.c src/sais.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/repeats.o: src/repeats.c src/sais.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.c src/sais.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/sais.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Oz $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
