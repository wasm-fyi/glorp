CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
CJSON_DIR := ../../../../vendor/cJSON
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mnontrapping-fptoint -mmultivalue \
          -mbulk-memory -msign-ext -fno-builtin -nostdlib -std=c11 -DNDEBUG \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(CJSON_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/cJSON.o obj/xxhash.o \
        obj/carr_madan.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cJSON.o: $(CJSON_DIR)/cJSON.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/carr_madan.o: src/carr_madan.c src/carr_madan.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/carr_madan.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
