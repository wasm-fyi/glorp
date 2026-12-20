CC  := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DGLORP_HEAP_BYTES=8388608u

COMMON_FLAGS := --target=wasm64 -Oz -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/heap.o \
	obj/bitstring.o \
	obj/beam_vm.o \
	obj/programs.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/heap.o: src/heap.cpp src/heap.hpp src/term.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bitstring.o: src/bitstring.cpp src/bitstring.hpp src/heap.hpp src/term.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/beam_vm.o: src/beam_vm.cpp src/beam_vm.hpp src/bitstring.hpp src/heap.hpp src/term.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/programs.o: src/programs.cpp src/programs.hpp src/beam_vm.hpp src/bitstring.hpp src/heap.hpp src/term.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/programs.hpp src/beam_vm.hpp src/term.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 -Oz $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
