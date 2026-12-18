CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/xxhash.o obj/decoder.o obj/interp.o obj/programs.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_STREAM -Wno-unused-parameter -c $< -o $@

obj/decoder.o: src/decoder.c src/wasm_vm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/interp.o: src/interp.c src/wasm_vm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/programs.o: src/programs.c src/wasm_vm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/wasm_vm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
