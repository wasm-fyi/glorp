CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Oz -mcpu=mvp \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576 -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/geom.h src/geom.c src/rgss.h src/rgss.c src/main.c $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC) $(CFLAGS) -c src/geom.c -o geom.o
	$(CC) $(CFLAGS) -c src/rgss.c -o rgss.o
	$(CC) $(CFLAGS) -c src/main.c -o main.o
	$(LD) $(LDFLAGS) glorp_shim.o glorp_math_fmt.o geom.o rgss.o main.o -o $(TARGET)
	wasm-opt --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -Oz $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
