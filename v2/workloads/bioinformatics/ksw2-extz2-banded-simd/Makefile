CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	$(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

CFLAGS   := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/ksw2_extz2_simd.o \
	obj/read_corpus.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ksw2_extz2_simd.o: src/ksw2_extz2_simd.cpp src/ksw2_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/read_corpus.o: src/read_corpus.cpp src/read_corpus.hpp src/ksw2_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/ksw2_types.hpp src/read_corpus.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
