CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_XXHASH := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -Oz \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_XXHASH) -Isrc \
	-DXXH_NO_STDLIB

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS)
LDFLAGS := --target=wasm32 -nostdlib -Wl,--no-entry -Wl,--export-dynamic -Wl,--strip-all

CXX_SRCS := src/arena.cpp src/packed.cpp src/codec.cpp src/workload.cpp src/main.cpp
C_SRCS := $(SHIM_DIR)/glorp_shim.c $(VENDOR_XXHASH)/xxhash.c
OBJS := arena.o packed.o codec.o workload.o main.o glorp_shim.o xxhash.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

arena.o: src/arena.cpp src/arena.hpp src/wire.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

packed.o: src/packed.cpp src/packed.hpp src/wire.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

codec.o: src/codec.cpp src/codec.hpp src/arena.hpp src/wire.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

workload.o: src/workload.cpp src/codec.hpp src/packed.hpp src/arena.hpp src/wire.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: $(VENDOR_XXHASH)/xxhash.c
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(CXX) $(LDFLAGS) -o $@ $(OBJS)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
