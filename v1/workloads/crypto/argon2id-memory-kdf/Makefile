LDC := ldc2
LD := wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC -mcpu=mvp --release --boundscheck=off -Oz
SRCS := src/blake2b.d src/blamka.d src/argon2id.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
