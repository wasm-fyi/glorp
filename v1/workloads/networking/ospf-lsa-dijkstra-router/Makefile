CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL

COMMON_FLAGS := --target=wasm32 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS       := $(COMMON_FLAGS) -std=c11

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/lsa_codec.o \
	obj/lsdb.o \
	obj/spf_engine.o \
	obj/topology.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/lsa_codec.o: src/lsa_codec.cpp src/lsa_codec.hpp src/ospf_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/lsdb.o: src/lsdb.cpp src/lsdb.hpp src/lsa_codec.hpp src/ospf_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/spf_engine.o: src/spf_engine.cpp src/spf_engine.hpp src/lsdb.hpp src/ospf_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/topology.o: src/topology.cpp src/topology.hpp src/spf_engine.hpp src/lsdb.hpp src/lsa_codec.hpp src/ospf_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/topology.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features -Oz $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
