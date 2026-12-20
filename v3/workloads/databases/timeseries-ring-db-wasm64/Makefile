DC := ldc2
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp -Os -release -boundscheck=off
LD := wasm-ld
LDFLAGS := --no-entry --export=benchmark --strip-all
SRCS := src/ring_tier.d src/rrd_db.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(DC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 $(LDFLAGS) -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f bench.o $(TARGET)
