LDC := ldc2
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/toml_types.d src/toml_emitter.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
