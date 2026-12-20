CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
CXXFLAGS := --target=wasm64 -std=c++20 -O2 -mcpu=mvp -fno-exceptions -fno-rtti -fno-builtin -nostdlib -Wall -Wextra -Werror -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
CFLAGS := --target=wasm64 -O2 -mcpu=mvp -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=262144 -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--export-dynamic

TARGET := out.wasm
OBJS := main.o superchip.o glorp_shim.o glorp_math_fmt.o

.PHONY: all clean

all: $(TARGET)

main.o: src/main.cpp src/superchip.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o

superchip.o: src/superchip.cpp src/superchip.hpp
	$(CXX) $(CXXFLAGS) -c src/superchip.cpp -o superchip.o

glorp_shim.o: src/glorp64_shim.c
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o glorp_shim.o

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c ../../../../shared/wasm_shim/glorp_math_fmt.c -o glorp_math_fmt.o

$(TARGET): $(OBJS)
	$(CXX) --target=wasm64 -mcpu=mvp -nostdlib $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
