CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := -O2 --target=wasm32 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals \
	-mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_INLINE_ALL

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/log_ring.o \
	obj/kv_fsm.o \
	obj/network.o \
	obj/raft_node.o \
	obj/cluster.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/log_ring.o: src/log_ring.cpp src/log_ring.hpp src/types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/kv_fsm.o: src/kv_fsm.cpp src/kv_fsm.hpp src/types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/network.o: src/network.cpp src/network.hpp src/types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/raft_node.o: src/raft_node.cpp src/raft_node.hpp src/log_ring.hpp src/kv_fsm.hpp src/network.hpp src/types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cluster.o: src/cluster.cpp src/cluster.hpp src/raft_node.hpp src/log_ring.hpp src/kv_fsm.hpp src/network.hpp src/types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/cluster.hpp src/raft_node.hpp src/log_ring.hpp src/kv_fsm.hpp src/network.hpp src/types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj *.o $(TARGET)
