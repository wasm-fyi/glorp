LDC := ldc2
LD := wasm-ld
DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint -betterC -mcpu=mvp --release --boundscheck=off -O3
SRCS := src/thrift_compact.d src/parquet_types.d src/parquet_codec.d src/corpus.d src/main.d
OBJS := thrift_compact.o parquet_types.o parquet_codec.o corpus.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

thrift_compact.o: src/thrift_compact.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

parquet_types.o: src/parquet_types.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

parquet_codec.o: src/parquet_codec.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

corpus.o: src/corpus.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

main.o: src/main.d
	$(LDC) $(DFLAGS) -Isrc -c -of=$@ $<

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) $(OBJS)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
