CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld

CFLAGS := --target=wasm32 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := present80.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

present80.o: src/present80.c src/present80.h
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.c src/present80.h
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
