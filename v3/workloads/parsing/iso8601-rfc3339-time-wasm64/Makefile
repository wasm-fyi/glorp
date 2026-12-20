CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS  := --target=wasm64 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint \
	-fno-builtin -nostdlib -std=c11 -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o iso_time.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: src/glorp64_shim.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

iso_time.o: src/iso_time.c src/iso_time.h
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.c src/iso_time.h
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 -Oz $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
