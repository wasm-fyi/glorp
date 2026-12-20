CC := /opt/homebrew/opt/llvm@20/bin/clang
CXX := /opt/homebrew/opt/llvm@20/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
MPACK_DIR := ../../../../vendor/mpack/src/mpack

MPACK_DEFS := -DMPACK_EXTENSIONS=1 -DMPACK_STDIO=0 -DMPACK_STDLIB=1 -DMPACK_DEBUG=0 \
              -DMPACK_BUILDER=1 -DMPACK_NODE=1 -DMPACK_WRITER=1 -DMPACK_READER=1 -DMPACK_EXPECT=1
COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=8388608u $(MPACK_DEFS) \
	-Isrc/compat -I$(MPACK_DIR) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
CFLAGS := $(COMMON_FLAGS) -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o mpack-common.o mpack-platform.o mpack-writer.o mpack-reader.o mpack-expect.o mpack-node.o value.o codec.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f *.o

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

mpack-common.o: $(MPACK_DIR)/mpack-common.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

mpack-platform.o: $(MPACK_DIR)/mpack-platform.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

mpack-writer.o: $(MPACK_DIR)/mpack-writer.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

mpack-reader.o: $(MPACK_DIR)/mpack-reader.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

mpack-expect.o: $(MPACK_DIR)/mpack-expect.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

mpack-node.o: $(MPACK_DIR)/mpack-node.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

value.o: src/value.cpp src/value.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

codec.o: src/codec.cpp src/codec.hpp src/value.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/codec.hpp src/value.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

clean:
	rm -f $(TARGET) *.o
