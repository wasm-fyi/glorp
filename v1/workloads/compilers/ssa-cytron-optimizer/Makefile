CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_INLINE_ALL

COMMON_FLAGS := --target=wasm32 -O3 -flto -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS       := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm32 -O3 -flto -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/ir.o \
	obj/dominator.o \
	obj/ssa_construct.o \
	obj/sccp.o \
	obj/dce.o \
	obj/ssa_deconstruct.o \
	obj/corpus.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ir.o: src/ir.cpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/dominator.o: src/dominator.cpp src/dominator.hpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/ssa_construct.o: src/ssa_construct.cpp src/ssa_construct.hpp src/dominator.hpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/sccp.o: src/sccp.cpp src/sccp.hpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/dce.o: src/dce.cpp src/dce.hpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/ssa_deconstruct.o: src/ssa_deconstruct.cpp src/ssa_deconstruct.hpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.cpp src/corpus.hpp src/ir.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/ir.hpp src/dominator.hpp src/ssa_construct.hpp src/sccp.hpp src/dce.hpp src/ssa_deconstruct.hpp src/corpus.hpp src/arena.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features -O3 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
