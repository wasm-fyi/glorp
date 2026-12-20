CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-DGLORP_HEAP_BYTES=4194304

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o glorp_math_fmt.o eig_pinv.o kernel.o nystrom.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

eig_pinv.o: src/eig_pinv.cpp src/eig_pinv.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

kernel.o: src/kernel.cpp src/kernel.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

nystrom.o: src/nystrom.cpp src/nystrom.hpp src/eig_pinv.hpp src/kernel.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/nystrom.hpp src/kernel.hpp src/eig_pinv.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
