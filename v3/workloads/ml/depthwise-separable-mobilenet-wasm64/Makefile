LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+reference-types,+mutable-globals --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -ffunction-sections -fdata-sections -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
SRCS := src/mobilenet_ops.d src/mobilenet_net.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(CC) $(CFLAGS) -c ../../../../shared/wasm_shim/glorp_math_fmt.c -o glorp_math_fmt.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) bench.o wasm_rt.o glorp_math_fmt.o
	rm -f bench.o wasm_rt.o glorp_math_fmt.o

clean:
	rm -f $(TARGET) bench.o wasm_rt.o glorp_math_fmt.o
