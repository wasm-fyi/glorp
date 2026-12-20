CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm64 -Os -mbulk-memory -msimd128 -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/mesh.o \
	obj/laplacian.o \
	obj/cg_solver.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/mesh.o: src/mesh.c src/mesh.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/laplacian.o: src/laplacian.c src/laplacian.h src/mesh.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/cg_solver.o: src/cg_solver.c src/cg_solver.h src/laplacian.h src/mesh.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/mesh.h src/laplacian.h src/cg_solver.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-memory64 --enable-bulk-memory --enable-simd --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue \
		--enable-reference-types --enable-mutable-globals \
		-Os $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
