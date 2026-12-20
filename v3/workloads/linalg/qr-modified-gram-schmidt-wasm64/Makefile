CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-DGLORP_HEAP_BYTES=2097152 \
	-Wall -Wextra -Werror

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o glorp_math_fmt.o mgs.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: src/glorp64_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

mgs.o: src/mgs.c src/mgs.h
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.c src/mgs.h
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
