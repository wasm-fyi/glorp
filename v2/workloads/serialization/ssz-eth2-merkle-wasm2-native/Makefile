CC := /opt/homebrew/opt/llvm@18/bin/clang
CXX := /opt/homebrew/opt/llvm@18/bin/clang++
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include
CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/sha256.o obj/ssz.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sha256.o: src/sha256.cpp src/sha256.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/ssz.o: src/ssz.cpp src/ssz.hpp src/sha256.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/ssz.hpp src/sha256.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
