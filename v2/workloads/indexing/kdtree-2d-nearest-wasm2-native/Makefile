DC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp -O3 -release -boundscheck=off
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib
LD := /opt/homebrew/bin/wasm-ld
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/main.d src/kdtree.d src/heap.d src/select.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(LD) $(LDFLAGS) -o $(TARGET) bench.o wasm_rt.o
	rm -f bench.o wasm_rt.o

clean:
	rm -f bench.o wasm_rt.o $(TARGET)
