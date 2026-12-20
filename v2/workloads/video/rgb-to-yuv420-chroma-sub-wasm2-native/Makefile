CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -DXXH_VECTOR=0 -Os -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/yuv420.hpp src/yuv420.cpp src/main.cpp $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o xxhash.o
	$(CXX) $(CXXFLAGS) -c src/yuv420.cpp -o yuv420.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) $(LDFLAGS) glorp_shim.o glorp_math_fmt.o xxhash.o yuv420.o main.o -o $(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
