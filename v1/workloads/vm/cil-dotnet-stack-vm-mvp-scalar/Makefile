LDC := ldc2
LD := /opt/homebrew/bin/wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC \
	-mattr=+bulk-memory,+reference-types,+sign-ext,+nontrapping-fptoint,+mutable-globals,+multivalue \
	--release --boundscheck=off -O3 -Isrc
SRCS := src/types.d src/opcodes.d src/heap.d src/metadata.d src/vm.d src/programs.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o *.o
