CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -O3 -flto -mnontrapping-fptoint -mmultivalue \
	-mreference-types -mmutable-globals -mbulk-memory -msign-ext \
	-fno-builtin -nostdlib -std=c11 -DNDEBUG \
	-DGLORP_HEAP_BYTES=262144u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/limiter.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/limiter.o: src/limiter.c src/limiter.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/limiter.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=limiter_step_request \
		--export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/limiter_hint.wasm: src/limiter_hint.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/limiter_hint.wasm
	$(WASM_MERGE) obj/c_part.wasm env obj/limiter_hint.wasm lim \
		--enable-nontrapping-float-to-int --enable-multivalue --enable-tail-call \
		--enable-bulk-memory --enable-sign-ext --enable-reference-types \
		--enable-mutable-globals -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
