NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -Oz -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=262144u -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/panicoverride.nim src/tage_tables.nim src/trace_gen.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/simd_accel.c Makefile
	$(NIM) c --cpu:wasm32 --os:standalone --threads:off --mm:arc -d:useMalloc --opt:size \
		--noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	mkdir -p .nimcache/obj
	for f in .nimcache/*.c; do $(CC) $(CFLAGS) -Wno-unused-variable -Wno-unused-function -c "$$f" -o ".nimcache/obj/$$(basename "$$f" .c).o"; done
	$(CC) $(CFLAGS) -c src/simd_accel.c -o .nimcache/obj/simd_accel.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o .nimcache/obj/glorp_shim.o
	$(LD) $(LDFLAGS) .nimcache/obj/*.o -o $(TARGET)
	wasm-opt --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals -Os $(TARGET) -o $(TARGET)
	rm -rf .nimcache

clean:
	rm -rf .nimcache $(TARGET)
