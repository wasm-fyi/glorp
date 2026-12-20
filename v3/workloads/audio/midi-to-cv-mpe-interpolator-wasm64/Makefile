LDC := ldc2
LD := wasm-ld
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp -Os -release -boundscheck=off
SRCS := src/mpe.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
