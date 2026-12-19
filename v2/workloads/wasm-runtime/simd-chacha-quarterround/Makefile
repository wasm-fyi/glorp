CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR       := ../../../../shared/wasm_shim
MONOCYPHER_DIR := ../../../../vendor/monocypher/src
XXHASH_DIR     := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MONOCYPHER_DIR) -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STDLIB -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/monocypher.o \
	obj/xxhash.o \
	obj/chacha_simd.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/monocypher.o: $(MONOCYPHER_DIR)/monocypher.c $(MONOCYPHER_DIR)/monocypher.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/chacha_simd.o: src/chacha_simd.c src/chacha_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/chacha_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
