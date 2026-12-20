DC := ldc2
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp -O3 -release -boundscheck=off
LD := wasm-ld
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/main.d src/bitstream.d src/lpc.d src/rice.d src/audio_gen.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 $(LDFLAGS) -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f bench.o $(TARGET)
