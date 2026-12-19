CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
VENDOR_STB := ../../../../vendor/stb

WASM2_FLAGS := --target=wasm32 -O2 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -DGLORP_HEAP_BYTES=4194304 \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_STB)

CXXFLAGS := $(WASM2_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(WASM2_FLAGS) -Wno-unused-parameter
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o glorp_math_fmt.o stereo_scene.o census.o sgm_aggregate.o disparity_post.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/sgm_types.hpp src/stereo_scene.hpp src/stereo_scene.cpp \
           src/census.hpp src/census.cpp src/sgm_aggregate.hpp src/sgm_aggregate.cpp \
           src/disparity_post.hpp src/disparity_post.cpp src/main.cpp \
           $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CXX) $(CXXFLAGS) -Wno-unused-function -c src/stereo_scene.cpp -o stereo_scene.o
	$(CXX) $(CXXFLAGS) -c src/census.cpp -o census.o
	$(CXX) $(CXXFLAGS) -c src/sgm_aggregate.cpp -o sgm_aggregate.o
	$(CXX) $(CXXFLAGS) -c src/disparity_post.cpp -o disparity_post.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f *.o $(TARGET)
