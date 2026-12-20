CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

DEFINES      := -DGLORP_HEAP_BYTES=2097152u
CFLAGS       := --target=wasm64 -O3 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint \
	-fno-builtin -nostdlib -std=c11 -I$(SHIM_DIR) -I$(SHIM_DIR)/include $(DEFINES) -Wall -Wextra -Werror
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o glorp_math_fmt.o entities.o tokenizer.o corpus.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: src/glorp64_shim.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

entities.o: src/entities.c src/entities.h
	$(CC) $(CFLAGS) -c $< -o $@

tokenizer.o: src/tokenizer.c src/tokenizer.h src/entities.h
	$(CC) $(CFLAGS) -c $< -o $@

corpus.o: src/corpus.c src/corpus.h
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.c src/tokenizer.h src/entities.h src/corpus.h
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 -O3 $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
