CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor/bzip2

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp -fno-builtin -nostdlib \
	-DBZ_NO_STDIO -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)

CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-implicit-fallthrough
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -nostdlib -Wl,--no-entry -Wl,--export-dynamic

BZ2_SRCS := \
	$(VENDOR_DIR)/blocksort.c \
	$(VENDOR_DIR)/huffman.c \
	$(VENDOR_DIR)/crctable.c \
	$(VENDOR_DIR)/randtable.c \
	$(VENDOR_DIR)/compress.c \
	$(VENDOR_DIR)/decompress.c \
	$(VENDOR_DIR)/bzlib.c

SHIM_SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c

CXX_SRCS := \
	src/corpus.cpp \
	src/pipeline.cpp \
	src/main.cpp

OBJS := \
	obj/blocksort.o \
	obj/huffman.o \
	obj/crctable.o \
	obj/randtable.o \
	obj/compress.o \
	obj/decompress.o \
	obj/bzlib.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/corpus.o \
	obj/pipeline.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/blocksort.o: $(VENDOR_DIR)/blocksort.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/huffman.o: $(VENDOR_DIR)/huffman.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/crctable.o: $(VENDOR_DIR)/crctable.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/randtable.o: $(VENDOR_DIR)/randtable.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/compress.o: $(VENDOR_DIR)/compress.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/decompress.o: $(VENDOR_DIR)/decompress.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bzlib.o: $(VENDOR_DIR)/bzlib.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.cpp src/corpus.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/pipeline.o: src/pipeline.cpp src/pipeline.hpp src/corpus.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/pipeline.hpp src/corpus.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
