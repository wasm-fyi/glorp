CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM -DXXH_INLINE_ALL

COMMON_FLAGS := --target=wasm32 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Werror
SHIM_CFLAGS := $(COMMON_FLAGS) -std=c11
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/lichao.o \
	obj/deque_cht.o \
	obj/dp_suites.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(SHIM_CFLAGS) -c $< -o $@

obj/lichao.o: src/lichao.c src/cht.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/deque_cht.o: src/deque_cht.c src/cht.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/dp_suites.o: src/dp_suites.c src/cht.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/cht.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
