CXX := /opt/homebrew/opt/llvm/bin/clang++
CXXFLAGS := --target=wasm32 -std=c++20 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-exceptions -fno-rtti \
	-Wl,--no-entry -Wl,--export-dynamic

SRCS := src/gemm.cpp src/main.cpp
HDRS := src/quant.hpp

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS)
	$(CXX) $(CXXFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm
