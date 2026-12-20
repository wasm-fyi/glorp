CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0

CFLAGS := --target=wasm64 -O2 -msimd128 -msign-ext -mnontrapping-fptoint -mbulk-memory \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark -z stack-size=131072 --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/metric.o \
	obj/cover_tree.o \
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

obj/metric.o: src/metric.c src/metric.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/cover_tree.o: src/cover_tree.c src/cover_tree.h src/metric.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/cover_tree.h src/metric.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	$(WASM_OPT) --enable-memory64 --enable-simd --enable-sign-ext --enable-nontrapping-float-to-int --enable-bulk-memory \
		--enable-multivalue --enable-reference-types --enable-mutable-globals \
		-O2 $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
