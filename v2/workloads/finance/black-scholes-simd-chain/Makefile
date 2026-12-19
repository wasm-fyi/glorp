CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES := -DNDEBUG -DGLORP_HEAP_BYTES=1048576u

CFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror $(INCLUDES) $(DEFINES)

LDFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections \
	-Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/bs_simd.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bs_simd.o: src/bs_simd.c src/bs_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/bs_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): Makefile $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
