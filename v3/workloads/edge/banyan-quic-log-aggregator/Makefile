CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
PHR_DIR := ../../../../vendor/picohttpparser
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -msimd128 -mrelaxed-simd -mbulk-memory \
	-mnontrapping-fptoint -msign-ext -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -DNDEBUG \
	-DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(PHR_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/picohttpparser.o \
        obj/xxhash.o obj/aggregator.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/picohttpparser.o: $(PHR_DIR)/picohttpparser.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-sign-compare -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/aggregator.o: src/aggregator.c src/banyan.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/banyan.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --export=banyan_ingest_batch \
		--export-memory --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
