LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
KISS_DIR := ../../../../vendor/kissfft

DFLAGS := -mtriple=wasm32-unknown-unknown-wasm -betterC -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+reference-types,+mutable-globals --release --boundscheck=off -O3
CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISS_DIR) -DGLORP_HEAP_BYTES=8388608u -DNDEBUG

SRCS := src/spectral_ops.d src/rk4_solver.d src/diagnostics.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) $(KISS_DIR)/kiss_fft.c $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c Makefile
	mkdir -p obj
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -c $(KISS_DIR)/kiss_fft.c -o obj/kiss_fft.o
	$(LDC) $(DFLAGS) -c -of=obj/bench.o $(SRCS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) obj/bench.o obj/kiss_fft.o obj/glorp_shim.o obj/glorp_math_fmt.o
	rm -rf obj

clean:
	rm -rf $(TARGET) obj
