CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STDLIB -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0

COMMON_FLAGS := --target=wasm64 -O2 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/xxhash.o \
	obj/bus.o \
	obj/csr.o \
	obj/alu.o \
	obj/cpu.o \
	obj/programs.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bus.o: src/bus.cpp src/bus.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/csr.o: src/csr.cpp src/csr.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/alu.o: src/alu.cpp src/alu.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpu.o: src/cpu.cpp src/cpu.hpp src/bus.hpp src/csr.hpp src/alu.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/programs.o: src/programs.cpp src/programs.hpp src/cpu.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/programs.hpp src/cpu.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
