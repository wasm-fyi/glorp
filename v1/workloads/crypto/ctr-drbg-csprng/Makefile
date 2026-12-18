CC := /opt/homebrew/opt/llvm@18/bin/clang
CXX := /opt/homebrew/opt/llvm@18/bin/clang++
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld

COMMON_FLAGS := --target=wasm32 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib \
	-I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
	-I../../../../vendor/tiny-AES-c -DAES128=1 -DECB=1 -DCBC=0 -DCTR=0
CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
LDFLAGS := --no-entry --export-dynamic

C_OBJS := aes.o glorp_shim.o
CXX_OBJS := ctr_drbg.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

aes.o: ../../../../vendor/tiny-AES-c/aes.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

ctr_drbg.o: src/ctr_drbg.cpp src/ctr_drbg.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/ctr_drbg.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(C_OBJS) $(CXX_OBJS)
	$(LD) $(LDFLAGS) $(C_OBJS) $(CXX_OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
