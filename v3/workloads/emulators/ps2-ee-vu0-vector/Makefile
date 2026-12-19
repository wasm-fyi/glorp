CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm32 -Os \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mtail-call -mextended-const -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/xxhash.o \
	obj/vu0_upper.o \
	obj/vu0_lower.o \
	obj/vu0_prog.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/vu0_upper.o: src/vu0_upper.cpp src/vu0.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/vu0_lower.o: src/vu0_lower.cpp src/vu0.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/vu0_prog.o: src/vu0_prog.cpp src/vu0.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/vu0.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): Makefile $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
