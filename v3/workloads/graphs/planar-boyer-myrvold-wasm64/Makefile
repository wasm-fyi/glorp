CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=25165824u

COMMON_FLAGS := --target=wasm64 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Werror
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm
OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/bm_graph.o \
	obj/bm_embed.o \
	obj/bm_kuratowski.o \
	obj/bm_verify.o \
	obj/corpus.o \
	obj/main.o

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bm_graph.o: src/bm_graph.cpp src/bm_graph.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bm_embed.o: src/bm_embed.cpp src/bm_embed.hpp src/bm_graph.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bm_kuratowski.o: src/bm_kuratowski.cpp src/bm_kuratowski.hpp src/bm_embed.hpp src/bm_graph.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bm_verify.o: src/bm_verify.cpp src/bm_verify.hpp src/bm_graph.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.cpp src/corpus.hpp src/bm_graph.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/corpus.hpp src/bm_embed.hpp src/bm_kuratowski.hpp src/bm_verify.hpp src/bm_graph.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
