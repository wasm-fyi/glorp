CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash
QOI_DIR := ../../../../vendor/qoi
STB_DIR := ../../../../vendor/stb

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
          -I$(XXHASH_DIR) -I$(QOI_DIR) -I$(STB_DIR)

OBJS := obj/scene.o obj/bvh.o obj/bsdf.o obj/bdpt.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/scene.o: src/scene.c src/scene.h src/vec3.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/bvh.o: src/bvh.c src/bvh.h src/scene.h src/vec3.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/bsdf.o: src/bsdf.c src/bsdf.h src/scene.h src/vec3.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/bdpt.o: src/bdpt.c src/bdpt.h src/bsdf.h src/bvh.h src/scene.h src/vec3.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/main.o: src/main.c src/bdpt.h src/bvh.h src/scene.h src/vec3.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
