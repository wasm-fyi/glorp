CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MONO_DIR := ../../../../vendor/monocypher/src
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MONO_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/monocypher.o obj/xxhash.o \
        obj/odoh.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/odoh.o: src/odoh.c src/odoh.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/odoh.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=odoh_process_c \
		--export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/odoh_exn.wasm: src/odoh_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/odoh_exn.wasm Makefile
	$(WASM_MERGE) obj/c_part.wasm env obj/odoh_exn.wasm env \
		--enable-exception-handling --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-reference-types \
		--enable-mutable-globals --enable-multivalue -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
