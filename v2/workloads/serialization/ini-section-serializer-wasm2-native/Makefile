CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152u \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o ini_codec.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f *.o

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

ini_codec.o: src/ini_codec.c src/ini_codec.h
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.c src/ini_codec.h
	$(CC) $(CFLAGS) -c $< -o $@

clean:
	rm -f $(TARGET) *.o
