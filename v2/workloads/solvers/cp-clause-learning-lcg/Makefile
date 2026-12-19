CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=12582912u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm32 -O2 -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11 -w

LDFLAGS := --target=wasm32 -O2 -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/int_var.o \
	obj/lcg_solver.o \
	obj/propagators.o \
	obj/benchmarks.o \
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

obj/int_var.o: src/int_var.cpp src/int_var.hpp src/lcg_solver.hpp src/sat_types.hpp src/containers.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/lcg_solver.o: src/lcg_solver.cpp src/lcg_solver.hpp src/int_var.hpp src/propagators.hpp src/sat_types.hpp src/containers.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/propagators.o: src/propagators.cpp src/propagators.hpp src/lcg_solver.hpp src/int_var.hpp src/sat_types.hpp src/containers.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/benchmarks.o: src/benchmarks.cpp src/benchmarks.hpp src/propagators.hpp src/lcg_solver.hpp src/int_var.hpp src/sat_types.hpp src/containers.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/benchmarks.hpp src/lcg_solver.hpp src/containers.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
