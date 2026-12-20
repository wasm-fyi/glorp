CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
MESHOPT_DIR := ../../../../vendor/meshoptimizer/src
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm64 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MESHOPT_DIR) -I$(XXHASH_DIR)
CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/meshopt_allocator.o \
	obj/meshopt_indexgenerator.o \
	obj/meshopt_vcacheoptimizer.o \
	obj/mesh_gen.o \
	obj/geodesic.o \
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

obj/meshopt_allocator.o: $(MESHOPT_DIR)/allocator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_indexgenerator.o: $(MESHOPT_DIR)/indexgenerator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_vcacheoptimizer.o: $(MESHOPT_DIR)/vcacheoptimizer.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/mesh_gen.o: src/mesh_gen.cpp src/mesh_gen.hpp | obj
	$(CXX) $(CXXFLAGS) -Werror -c $< -o $@

obj/geodesic.o: src/geodesic.cpp src/geodesic.hpp src/mesh_gen.hpp | obj
	$(CXX) $(CXXFLAGS) -Werror -c $< -o $@

obj/main.o: src/main.cpp src/geodesic.hpp src/mesh_gen.hpp | obj
	$(CXX) $(CXXFLAGS) -Werror -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
