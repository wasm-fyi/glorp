CC  := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608ULL -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm64 -O2 \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mtail-call -mextended-const -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS  := -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	glorp_shim.o \
	xxhash.o \
	swiss_table.o \
	main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h
	$(CC) $(CFLAGS) -c $< -o $@

swiss_table.o: src/swiss_table.cpp src/swiss_table.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/swiss_table.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): Makefile $(OBJS)
	$(CXX) $(COMMON_FLAGS) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f $(OBJS) $(TARGET)
