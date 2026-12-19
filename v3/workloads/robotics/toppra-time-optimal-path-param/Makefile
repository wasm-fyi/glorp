CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -std=c11 -fwasm-exceptions -mmultivalue \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/spline.o obj/reachability.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/spline.o: src/spline.c src/toppra.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/reachability.o: src/reachability.c src/toppra.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/toppra.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/toppra_mem.wasm: src/toppra_mem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/toppra_mem.wasm Makefile
	$(WASM_MERGE) --enable-multimemory --enable-extended-const --enable-exception-handling \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		obj/core.wasm env obj/toppra_mem.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
