LDC := ldc2
LD := wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC --release --boundscheck=off -O3
SRCS := src/cpu.d src/modrm.d src/alu.d src/exec.d src/programs.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
