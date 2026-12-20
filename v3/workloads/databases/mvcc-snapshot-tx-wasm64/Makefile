CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint \
	-fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c src/mvcc.c src/main.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/mvcc.h src/mvcc.c src/main.c src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC) $(CFLAGS) -c src/mvcc.c -o mvcc.o
	$(CC) $(CFLAGS) -c src/main.c -o main.o
	$(LD) -mwasm64 $(LDFLAGS) glorp_shim.o glorp_math_fmt.o mvcc.o main.o -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 -Oz $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
