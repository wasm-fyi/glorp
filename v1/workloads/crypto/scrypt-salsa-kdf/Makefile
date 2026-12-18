CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -O3 -flto -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/sha256.o obj/scrypt.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sha256.o: src/sha256.c src/sha256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/scrypt.o: src/scrypt.c src/scrypt.h src/sha256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/scrypt.h src/sha256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
