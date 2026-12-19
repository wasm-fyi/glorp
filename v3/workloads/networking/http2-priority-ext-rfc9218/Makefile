CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
PHR_DIR  := ../../../../vendor/picohttpparser
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Oz -mextended-const -mmultivalue -mbulk-memory -msign-ext \
          -mnontrapping-fptoint -mreference-types -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(PHR_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/picohttpparser.o obj/xxhash.o \
        obj/rfc9218.o obj/main.o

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

obj/rfc9218.o: src/rfc9218.c src/rfc9218.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/rfc9218.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/prio_sched.wasm: src/prio_sched.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/prio_sched.wasm Makefile
	$(WASM_MERGE) obj/c_part.wasm env obj/prio_sched.wasm env \
		--enable-extended-const --enable-multivalue --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-mutable-globals -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
