CXX := /opt/homebrew/opt/llvm/bin/clang++
CXXFLAGS := --target=wasm32 -std=c++20 -O3 -mtail-call -mbulk-memory -msign-ext \
            -mnontrapping-fptoint -nostdlib -fno-rtti -fno-exceptions \
            -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SRCS := src/vm.cpp src/main.cpp

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/vm.hpp
	$(CXX) $(CXXFLAGS) $(LDFLAGS) $(SRCS) -o $@

clean:
	rm -f out.wasm
