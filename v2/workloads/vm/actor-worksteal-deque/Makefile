LDC := ldc2
CC := /opt/homebrew/opt/llvm@18/bin/clang
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_OPT := wasm-opt
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC \
	-mattr=+bulk-memory,+reference-types,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue \
	--release --boundscheck=off -O3 -Isrc
CFLAGS := --target=wasm32 -O3 -mbulk-memory -mreference-types -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib
SRCS := src/deque.d src/scheduler.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o wasm_rt.o
	$(WASM_OPT) --enable-bulk-memory --enable-reference-types --enable-sign-ext --enable-nontrapping-float-to-int --enable-multivalue --enable-mutable-globals -O3 $(TARGET) -o $(TARGET)
	rm -f bench.o wasm_rt.o

clean:
	rm -f $(TARGET) bench.o wasm_rt.o *.o
