CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
VENDOR_STB := ../../../../vendor/stb
VENDOR_QOI := ../../../../vendor/qoi
VENDOR_XXHASH := ../../../../vendor/xxHash
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory -mextended-const \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-builtin -std=c11 \
	-DGLORP_HEAP_BYTES=16777216u -DXXH_NO_XXH3 \
	-Isrc -I$(VENDOR_STB) -I$(VENDOR_QOI) -I$(VENDOR_XXHASH) -I$(SHIM_DIR) -I$(SHIM_DIR)/include

OBJS := \
	obj/scene_gen.o \
	obj/preprocess.o \
	obj/radix_sort.o \
	obj/raster_tiles.o \
	obj/main.o \
	obj/xxhash.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/scene_gen.o: src/scene_gen.c src/gs_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/preprocess.o: src/preprocess.c src/gs_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/radix_sort.o: src/radix_sort.c src/gs_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/raster_tiles.o: src/raster_tiles.c src/gs_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/gs_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_XXHASH)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
