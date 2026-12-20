DC := ldc2
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp -Os -release -boundscheck=off
LD := wasm-ld
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/ring_tier.d src/rrd_db.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) $(LDFLAGS) -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f bench.o $(TARGET)
