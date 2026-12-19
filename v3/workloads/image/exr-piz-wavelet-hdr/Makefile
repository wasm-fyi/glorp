CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -Oz -std=c11 \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

APP_CFLAGS := $(CFLAGS) -Wall -Wextra -Werror

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/half_simd.o obj/wavelet.o obj/huffman.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c $(XXH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/%.o: src/%.c src/piz.h | obj
	$(CC) $(APP_CFLAGS) -c $< -o $@

$(TARGET): Makefile $(OBJS)
	$(CC) $(CFLAGS) -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
