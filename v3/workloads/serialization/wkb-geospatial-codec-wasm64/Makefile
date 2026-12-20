CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_XXHASH := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -O3 -flto \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -DGLORP_HEAP_BYTES=262144u -DXXH_NO_STDLIB \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_XXHASH)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/wkb.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_XXHASH)/xxhash.c | obj
	$(CC) $(CFLAGS) -mno-simd128 -DXXH_VECTOR=0 -c $< -o $@

obj/wkb.o: src/wkb.c src/wkb.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/main.o: src/main.c src/wkb.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
