CXX := /opt/homebrew/opt/llvm/bin/clang++
CXXFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -std=c++20 -Os -mcpu=mvp -fno-exceptions -fno-rtti -fno-builtin -nostdlib -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SRCS := src/pic8259.cpp src/main.cpp
OBJS := pic8259.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

pic8259.o: src/pic8259.cpp src/pic8259.hpp
	$(CXX) $(CXXFLAGS) -c src/pic8259.cpp -o pic8259.o

main.o: src/main.cpp src/pic8259.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o

$(TARGET): $(OBJS)
	$(CXX) --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -mcpu=mvp -nostdlib $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
