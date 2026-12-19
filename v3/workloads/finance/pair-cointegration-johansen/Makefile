CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -Oz -msimd128 -mrelaxed-simd -mbulk-memory \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_NO_STREAM \
	-DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON) -std=c11

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/linalg.o \
	obj/adf.o \
	obj/johansen.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c $(XXH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/linalg.o: src/linalg.cpp src/coint.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/adf.o: src/adf.cpp src/coint.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/johansen.o: src/johansen.cpp src/coint.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/coint.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
