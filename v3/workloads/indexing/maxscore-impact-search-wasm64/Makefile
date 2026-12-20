CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm64 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra \
	-DGLORP_HEAP_BYTES=8388608 \
	-DXXH_VECTOR=0 -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
	-DLZ4_FREESTANDING=0 -DLZ4_HEAPMODE=1 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-I$(VENDOR_DIR)/xxHash -I$(VENDOR_DIR)/lz4/lib

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/lz4.o \
	obj/index.o \
	obj/maxscore.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(VENDOR_DIR)/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-unused-function -Wno-sign-compare -c $< -o $@

obj/lz4.o: $(VENDOR_DIR)/lz4/lib/lz4.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-unused-function -Wno-sign-compare -c $< -o $@

obj/index.o: src/index.c src/index.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/maxscore.o: src/maxscore.c src/index.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/index.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
