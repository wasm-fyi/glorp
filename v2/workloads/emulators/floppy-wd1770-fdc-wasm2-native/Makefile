CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CXXFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -std=c++20 -O3 -mcpu=mvp -fno-exceptions -fno-rtti -fno-builtin -nostdlib -Wall -Wextra -Werror -I$(SHIM_DIR) -I$(SHIM_DIR)/include
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=524288 -I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --strip-all

TARGET := out.wasm
OBJS := wd1770.o main.o glorp_shim.o glorp_math_fmt.o

.PHONY: all clean

all: $(TARGET)

wd1770.o: src/wd1770.cpp src/wd1770.hpp src/mfm_disk.hpp src/crc16.hpp
	$(CXX) $(CXXFLAGS) -c src/wd1770.cpp -o wd1770.o

main.o: src/main.cpp src/wd1770.hpp src/mfm_disk.hpp src/crc16.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
