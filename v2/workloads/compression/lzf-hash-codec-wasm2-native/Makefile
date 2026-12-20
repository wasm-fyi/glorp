CXX := /opt/homebrew/opt/llvm/bin/clang++
CXXFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -std=c++20 -O3 -flto -mcpu=mvp -fno-builtin -nostdlib -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic -Wl,-mllvm,-mcpu=mvp

SRCS := src/lzf.cpp src/main.cpp
HDRS := src/lzf.hpp src/corpus.hpp
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) $(HDRS)
	$(CXX) $(CXXFLAGS) $(LDFLAGS) $(SRCS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
