CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR    := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR)
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=2097152u

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	$(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/kiss_fft.o \
	obj/kiss_fftr.o \
	obj/mfcc.o \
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

obj/kiss_fft.o: $(KISSFFT_DIR)/kiss_fft.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kiss_fftr.o: $(KISSFFT_DIR)/kiss_fftr.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/mfcc.o: src/mfcc.cpp src/mfcc.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/mfcc.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
