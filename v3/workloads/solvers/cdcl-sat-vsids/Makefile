CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
                -fno-builtin -nostdlib -Wall -Wextra -Werror \
                -DGLORP_HEAP_BYTES=8388608u \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/arena.o obj/solver.o obj/cnf_suite.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/arena.o: src/arena.cpp src/arena.hpp src/types.hpp src/vec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/solver.o: src/solver.cpp src/solver.hpp src/arena.hpp src/heap.hpp src/types.hpp src/vec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cnf_suite.o: src/cnf_suite.cpp src/cnf_suite.hpp src/types.hpp src/vec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/solver.hpp src/cnf_suite.hpp src/types.hpp src/vec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0 -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(CXX) --target=wasm32 -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
