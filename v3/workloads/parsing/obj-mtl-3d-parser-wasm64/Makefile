LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
	-mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+reference-types \
	--release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -DNDEBUG \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0

SRCS := src/obj_parser.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -Wno-unused-parameter -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXHASH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark -z stack-size=262144 --gc-sections --strip-all -o $(TARGET) bench.o glorp_shim.o glorp_math_fmt.o xxhash.o
	rm -f bench.o glorp_shim.o glorp_math_fmt.o xxhash.o

clean:
	rm -f $(TARGET) bench.o glorp_shim.o glorp_math_fmt.o xxhash.o
