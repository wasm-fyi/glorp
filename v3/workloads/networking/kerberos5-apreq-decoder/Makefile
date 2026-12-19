CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
AES_DIR  := ../../../../vendor/tiny-AES-c
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -DCBC=1 -DECB=0 -DCTR=0 -DAES128=1 \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(AES_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/aes.o obj/xxhash.o \
        obj/der.o obj/krb5_codec.o obj/corpus.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/aes.o: $(AES_DIR)/aes.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/der.o: src/der.c src/krb5.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/krb5_codec.o: src/krb5_codec.c src/krb5.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/corpus.o: src/corpus.c src/krb5.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/krb5.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=krb5_validate_exchange_c \
		--export=__stack_pointer --export-memory --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/krb5_gc_exn.wasm: src/krb5_gc_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/krb5_gc_exn.wasm Makefile
	$(WASM_MERGE) obj/c_part.wasm env obj/krb5_gc_exn.wasm env \
		--enable-gc --enable-exception-handling --enable-tail-call \
		--enable-reference-types --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-mutable-globals \
		--enable-multivalue -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
