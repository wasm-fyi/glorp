CXX := /opt/homebrew/opt/llvm/bin/clang++
CXXFLAGS := --target=wasm32 -std=c++20 -O3 -flto \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-exceptions -fno-rtti \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SRCS := src/gift128.cpp src/cofb.cpp src/main.cpp
HDRS := src/gift128.hpp

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CXX) $(CXXFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm *.o
