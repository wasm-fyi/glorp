CXX := /opt/homebrew/opt/llvm@20/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

CXXFLAGS := --target=wasm32 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-std=c++20 -fno-exceptions -fno-rtti -fno-builtin -nostdlib \
	-Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := serpent.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

serpent.o: src/serpent.cpp src/serpent.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/serpent.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
