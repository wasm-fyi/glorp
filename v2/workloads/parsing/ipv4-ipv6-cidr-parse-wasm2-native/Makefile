CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -flto -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all -mllvm -mcpu=mvp -mllvm -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint

OBJS := glorp_shim.o ip_cidr.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

ip_cidr.o: src/ip_cidr.cpp src/ip_cidr.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/ip_cidr.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
