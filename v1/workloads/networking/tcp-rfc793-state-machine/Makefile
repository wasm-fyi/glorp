CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -Oz -mcpu=mvp \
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
	obj/tcp_wire.o \
	obj/sack_scoreboard.o \
	obj/tcp_fsm.o \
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

obj/tcp_wire.o: src/tcp_wire.cpp src/tcp_wire.hpp src/tcp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/sack_scoreboard.o: src/sack_scoreboard.cpp src/sack_scoreboard.hpp src/tcp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/tcp_fsm.o: src/tcp_fsm.cpp src/tcp_fsm.hpp src/tcp_wire.hpp src/sack_scoreboard.hpp src/tcp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/tcp_fsm.hpp src/tcp_wire.hpp src/sack_scoreboard.hpp src/tcp_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
