NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -Oz -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STDLIB -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0 \
	-I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/panicoverride.nim src/strpool.nim src/lexer.nim src/proto_ast.nim src/proto_parser.nim src/textproto_parser.nim src/main.nim
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	$(CC) $(CFLAGS) -Wno-unused-function -Wno-unused-parameter -c .nimcache/*.c src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXHASH_DIR)/xxhash.c
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all *.o -o $(TARGET)
	wasm-opt --enable-memory64 --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals -Oz $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
