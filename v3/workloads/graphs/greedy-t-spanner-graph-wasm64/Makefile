CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm64 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG -std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Werror

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/spanner.o \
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

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/spanner.o: src/spanner.c src/spanner.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/spanner.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): Makefile $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
