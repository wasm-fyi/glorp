CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
VENDOR_STB := ../../../../vendor/stb
VENDOR_QOI := ../../../../vendor/qoi
VENDOR_XXHASH := ../../../../vendor/xxHash
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-builtin -std=c11 \
	-DGLORP_HEAP_BYTES=16777216u -DXXH_NO_XXH3 -DXXH_VECTOR=0 -DQOI_NO_STDIO \
	-Isrc -I$(VENDOR_STB) -I$(VENDOR_QOI) -I$(VENDOR_XXHASH) -I$(SHIM_DIR) -I$(SHIM_DIR)/include

OBJS := \
	obj/grid_build.o \
	obj/hdda.o \
	obj/volume_render.o \
	obj/main.o \
	obj/xxhash.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/grid_build.o: src/grid_build.c src/nanovdb.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/hdda.o: src/hdda.c src/nanovdb.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/volume_render.o: src/volume_render.c src/nanovdb.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/nanovdb.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_XXHASH)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
