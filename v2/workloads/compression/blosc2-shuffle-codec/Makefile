CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

COMMON_FLAGS := --target=wasm32 -O2 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -ffunction-sections -fdata-sections \
	-DXXH_VECTOR=0 -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-I$(VENDOR_DIR)/xxHash -I$(VENDOR_DIR)/lz4/lib

CFLAGS   := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-sign-compare -Wno-unused-function
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o glorp_math_fmt.o lz4.o lz4hc.o xxhash.o \
	simd_shuffle.o blosc2_codec.o datasets.o main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

lz4.o: $(VENDOR_DIR)/lz4/lib/lz4.c
	$(CC) $(CFLAGS) -DLZ4_FREESTANDING=0 -DLZ4_HEAPMODE=1 -c $< -o $@

lz4hc.o: $(VENDOR_DIR)/lz4/lib/lz4hc.c
	$(CC) $(CFLAGS) -DLZ4_HEAPMODE=1 -DLZ4HC_HEAPMODE=1 -c $< -o $@

xxhash.o: $(VENDOR_DIR)/xxHash/xxhash.c
	$(CC) $(CFLAGS) -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' -c $< -o $@

simd_shuffle.o: src/simd_shuffle.cpp src/simd_shuffle.hpp src/blosc2_format.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

blosc2_codec.o: src/blosc2_codec.cpp src/blosc2_codec.hpp src/simd_shuffle.hpp src/blosc2_format.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

datasets.o: src/datasets.cpp src/datasets.hpp src/simd_shuffle.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/blosc2_codec.hpp src/datasets.hpp src/simd_shuffle.hpp src/blosc2_format.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f *.o $(TARGET)
