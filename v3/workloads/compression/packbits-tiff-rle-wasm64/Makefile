DC := ldc2
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp -O3 -flto=full --fno-builtin --boundscheck=off --checkaction=halt
LD := wasm-ld
LDFLAGS := --no-entry --export=benchmark

SRCS := src/main.d src/packbits.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 $(LDFLAGS) -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
