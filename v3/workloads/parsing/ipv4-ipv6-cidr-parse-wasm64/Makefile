CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm64 -O3 -flto -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all -mllvm -mcpu=mvp -mllvm -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint

OBJS := glorp_shim.o ip_cidr.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: src/glorp64_shim.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

ip_cidr.o: src/ip_cidr.cpp src/ip_cidr.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/ip_cidr.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
