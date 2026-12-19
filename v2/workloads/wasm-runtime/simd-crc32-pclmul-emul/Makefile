CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DGLORP_HEAP_BYTES=262144u

CFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/pclmul_simd.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/pclmul_simd.o: src/pclmul_simd.c src/pclmul_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/pclmul_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
