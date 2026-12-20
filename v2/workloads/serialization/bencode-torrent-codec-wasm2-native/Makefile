LDC := ldc2
LD := wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/types.d src/parser.d src/encoder.d src/torrent.d src/main.d
OBJS := types.o parser.o encoder.o torrent.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

types.o: src/types.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

parser.o: src/parser.d src/types.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

encoder.o: src/encoder.d src/types.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

torrent.o: src/torrent.d src/types.d src/parser.d src/encoder.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

main.o: src/main.d src/types.d src/parser.d src/encoder.d src/torrent.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) $(OBJS)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
