CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor/zlib

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib \
	-DZ_SOLO -DSTDC -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)

VENDOR_CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-implicit-fallthrough -Wno-shift-negative-value
SRC_CFLAGS := $(COMMON_FLAGS) -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -nostdlib -Wl,--no-entry -Wl,--export-dynamic

OBJS := \
	obj/adler32.o \
	obj/crc32.o \
	obj/deflate.o \
	obj/trees.o \
	obj/inflate.o \
	obj/inftrees.o \
	obj/inffast.o \
	obj/zutil.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/corpus.o \
	obj/codec.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/adler32.o: $(VENDOR_DIR)/adler32.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/crc32.o: $(VENDOR_DIR)/crc32.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/deflate.o: $(VENDOR_DIR)/deflate.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/trees.o: $(VENDOR_DIR)/trees.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/inflate.o: $(VENDOR_DIR)/inflate.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/inftrees.o: $(VENDOR_DIR)/inftrees.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/inffast.o: $(VENDOR_DIR)/inffast.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/zutil.o: $(VENDOR_DIR)/zutil.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.c src/corpus.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/codec.o: src/codec.c src/codec.h src/corpus.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/codec.h src/corpus.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
