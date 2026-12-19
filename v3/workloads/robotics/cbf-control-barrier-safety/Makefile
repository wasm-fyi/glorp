CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm64 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call \
	-mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152u \
	-DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11 -Wall -Wextra

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
	obj/qp_active_set.o obj/cbf_scenarios.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/qp_active_set.o: src/qp_active_set.cpp src/cbf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cbf_scenarios.o: src/cbf_scenarios.cpp src/cbf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/cbf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(CXX) --target=wasm64 -flto -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--export-memory \
		-Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
