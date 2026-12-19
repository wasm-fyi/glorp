CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
VENDOR_QOI := ../../../../vendor/qoi
VENDOR_XXHASH := ../../../../vendor/xxHash
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-builtin -std=c11 \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_XXH3 -DXXH_VECTOR=0 -DQOI_NO_STDIO \
	-Isrc -I$(VENDOR_QOI) -I$(VENDOR_XXHASH) -I$(SHIM_DIR) -I$(SHIM_DIR)/include

OBJS := \
	obj/spectrum.o \
	obj/materials.o \
	obj/scene.o \
	obj/pathtrace.o \
	obj/main.o \
	obj/xxhash.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/spectrum.o: src/spectrum.c src/spectral.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/materials.o: src/materials.c src/spectral.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/scene.o: src/scene.c src/spectral.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/pathtrace.o: src/pathtrace.c src/spectral.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/spectral.h | obj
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
