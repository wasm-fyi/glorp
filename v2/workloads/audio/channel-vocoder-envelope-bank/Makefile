CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm32 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-msimd128 -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	$(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm32 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-msimd128 -mmultivalue -mreference-types -mmutable-globals -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/vocoder.o \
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

obj/vocoder.o: src/vocoder.cpp src/vocoder.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/vocoder.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) --target=wasm32 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
		-msimd128 -mmultivalue -mreference-types -mmutable-globals -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
