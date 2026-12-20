CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
CJSON_DIR := ../../../../vendor/cJSON

COMMON_FLAGS := --target=wasm64 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -mno-mutable-globals -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u \
	-I$(CJSON_DIR) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
CFLAGS := $(COMMON_FLAGS) -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o fmt_compat.o cJSON.o emitter.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f *.o

glorp_shim.o: src/glorp64_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

fmt_compat.o: src/fmt_compat.c
	$(CC) $(CFLAGS) -Werror -c $< -o $@

cJSON.o: $(CJSON_DIR)/cJSON.c $(CJSON_DIR)/cJSON.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

emitter.o: src/emitter.cpp src/emitter.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/emitter.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

clean:
	rm -f $(TARGET) *.o
