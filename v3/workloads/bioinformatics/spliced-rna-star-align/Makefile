LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -O2 -release \
          --boundscheck=off \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+multivalue,+extended-const

CFLAGS := --target=wasm64 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mextended-const -fno-builtin -nostdlib \
          -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I../../../../shared/wasm_shim/include -I$(XXH_DIR)

SRCS := src/types.d src/genome_sim.d src/suffix_array.d src/mmp_search.d src/splice_dp.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/wasm_rt.c Makefile
	$(LDC) $(DFLAGS) -c -of=bench.o $(SRCS)
	$(CC) $(CFLAGS) -c src/wasm_rt.c -o wasm_rt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144 \
	      -o $(TARGET) bench.o wasm_rt.o xxhash.o
	rm -f bench.o wasm_rt.o xxhash.o
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bench.o wasm_rt.o xxhash.o
