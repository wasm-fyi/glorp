LDC := ldc2
LD := wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/types.d src/extsort.d src/merge_join.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
