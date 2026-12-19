CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -DNDEBUG \
	-DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM -DXXH_INLINE_ALL \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -O3 -flto -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/dna.o \
	obj/kmer_graph.o \
	obj/unitig.o \
	obj/simplify.o \
	obj/contig.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)
	rm -rf obj

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/dna.o: src/dna.cpp src/dna.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/kmer_graph.o: src/kmer_graph.cpp src/kmer_graph.hpp src/dna.hpp src/arena.hpp $(XXHASH_DIR)/xxhash.h | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/unitig.o: src/unitig.cpp src/unitig.hpp src/kmer_graph.hpp src/dna.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/simplify.o: src/simplify.cpp src/simplify.hpp src/unitig.hpp src/kmer_graph.hpp src/dna.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/contig.o: src/contig.cpp src/contig.hpp src/unitig.hpp src/kmer_graph.hpp src/dna.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/contig.hpp src/simplify.hpp src/unitig.hpp src/kmer_graph.hpp src/dna.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj *.o $(TARGET)
