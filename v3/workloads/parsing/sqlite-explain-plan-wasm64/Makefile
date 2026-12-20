CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STDLIB -DXXH_STATIC_LINKING_ONLY -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0

CFLAGS := --target=wasm64 -O3 \
	-msimd128 -mreference-types -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror -DNDEBUG $(INCLUDES) $(DEFINES)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/lexer.o \
	obj/ddl_parser.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -Wno-macro-redefined -c $< -o $@

obj/lexer.o: src/lexer.c src/lexer.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ddl_parser.o: src/ddl_parser.c src/ddl_parser.h src/ddl_ast.h src/lexer.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/ddl_parser.h src/ddl_ast.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
