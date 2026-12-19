NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -Os \
	-mtail-call -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mextended-const -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

SRCS := src/main.nim src/iban.nim src/corpus.nim src/sax_parser.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/camt_exn.wasm: src/camt_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): Makefile $(SRCS) src/camt_tail.c src/camt_tail.h obj/camt_exn.wasm | obj
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off \
		-d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size --checks:off src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o" || exit 1; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/camt_tail.c -o obj/camt_tail.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--export=nim_parse_ntry_step --export=nim_recover_ntry \
		--gc-sections --strip-all obj/*.o -o obj/nim_part.wasm
	$(WASM_MERGE) --enable-exception-handling --enable-tail-call --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-extended-const \
		--enable-multivalue --enable-reference-types --enable-mutable-globals \
		obj/nim_part.wasm env obj/camt_exn.wasm env -o $(TARGET)
	rm -rf .nimcache obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
