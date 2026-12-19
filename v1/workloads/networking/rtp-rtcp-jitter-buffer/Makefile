CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O2 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -DNDEBUG \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/rtp_packet.o \
	obj/rtcp_codec.o \
	obj/jitter_buffer.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -DXXH_NO_STDLIB -c $< -o $@

obj/rtp_packet.o: src/rtp_packet.cpp src/rtp_packet.hpp src/rtp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/rtcp_codec.o: src/rtcp_codec.cpp src/rtcp_codec.hpp src/rtp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/jitter_buffer.o: src/jitter_buffer.cpp src/jitter_buffer.hpp src/rtp_packet.hpp src/rtcp_codec.hpp src/rtp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/jitter_buffer.hpp src/rtp_packet.hpp src/rtcp_codec.hpp src/rtp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
