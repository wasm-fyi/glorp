CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-DGLORP_HEAP_BYTES=8388608

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o balance.o hessenberg.o francis_qr.o schur_reorder.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

balance.o: src/balance.cpp src/balance.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

hessenberg.o: src/hessenberg.cpp src/hessenberg.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

francis_qr.o: src/francis_qr.cpp src/francis_qr.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

schur_reorder.o: src/schur_reorder.cpp src/schur_reorder.hpp src/francis_qr.hpp src/matrix.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/matrix.hpp src/balance.hpp src/hessenberg.hpp src/francis_qr.hpp src/schur_reorder.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
