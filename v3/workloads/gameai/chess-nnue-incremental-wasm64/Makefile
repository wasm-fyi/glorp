CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM=1 -DXXH_NO_XXH3=1 -DXXH_VECTOR=0

COMMON_FLAGS := --target=wasm64 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm64 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections \
	-Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/bitboard.o \
	obj/nnue.o \
	obj/search.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bitboard.o: src/bitboard.cpp src/bitboard.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/nnue.o: src/nnue.cpp src/nnue.hpp src/bitboard.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/search.o: src/search.cpp src/search.hpp src/nnue.hpp src/bitboard.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/search.hpp src/nnue.hpp src/bitboard.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-memory64 --enable-simd --enable-nontrapping-float-to-int --enable-bulk-memory \
		--enable-sign-ext --enable-reference-types --enable-multivalue --enable-mutable-globals \
		-O3 $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
