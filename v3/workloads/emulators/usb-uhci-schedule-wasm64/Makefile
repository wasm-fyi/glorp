LDC := ldc2
LD := /opt/homebrew/bin/wasm-ld
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+reference-types,+mutable-globals --release --boundscheck=off -O3
SRCS := src/uhci_types.d src/usb_wire.d src/uhci_hc.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o
	rm -f bench.o

clean:
	rm -f $(TARGET) bench.o
