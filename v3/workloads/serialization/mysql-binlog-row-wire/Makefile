CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
ZLIB_DIR := ../../../../vendor/zlib

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mextended-const -mbulk-memory \
	-msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576u -DZ_SOLO -DSTDC \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(ZLIB_DIR)

VENDOR_CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-implicit-fallthrough -Wno-shift-negative-value
SRC_CFLAGS := $(COMMON_FLAGS) -Wall -Wextra -Werror

OBJS := \
	obj/glorp_shim.o \
	obj/crc32.o \
	obj/zutil.o \
	obj/simd_scan.o \
	obj/binlog_codec.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/crc32.o: $(ZLIB_DIR)/crc32.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/zutil.o: $(ZLIB_DIR)/zutil.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/simd_scan.o: src/simd_scan.c src/binlog_wire.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/binlog_codec.o: src/binlog_codec.c src/binlog_wire.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/binlog_wire.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/ext_const.wasm: src/ext_const.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/ext_const.wasm Makefile
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-extended-const \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals \
		obj/c_part.wasm env obj/ext_const.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
