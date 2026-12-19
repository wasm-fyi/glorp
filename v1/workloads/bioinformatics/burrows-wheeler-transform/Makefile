CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O2 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152 \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/bwt.hpp src/bwt.cpp src/contig_gen.hpp src/contig_gen.cpp src/main.cpp $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -DXXH_NO_STDLIB -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(CXX) $(CXXFLAGS) -c src/bwt.cpp -o bwt.o
	$(CXX) $(CXXFLAGS) -c src/contig_gen.cpp -o contig_gen.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) $(LDFLAGS) glorp_shim.o glorp_math_fmt.o xxhash.o bwt.o contig_gen.o main.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
