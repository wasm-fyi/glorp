CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL

COMMON_FLAGS := --target=wasm32 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
SRC_CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter
SHIM_CFLAGS  := $(COMMON_FLAGS) -std=c11

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/lexer.o \
	obj/parser.o \
	obj/sema.o \
	obj/codegen.o \
	obj/wasm_vm.o \
	obj/programs.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(SHIM_CFLAGS) -c $< -o $@

obj/lexer.o: src/lexer.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/parser.o: src/parser.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/sema.o: src/sema.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/codegen.o: src/codegen.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/wasm_vm.o: src/wasm_vm.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/programs.o: src/programs.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/compiler.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features -Oz $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
