C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -flto -mcpu=mvp -fno-builtin -Wno-override-module -nostdlib -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := -Xlinker --strip-debug -Xlinker --no-entry -Xlinker --export=benchmark -Xlinker -mllvm -Xlinker -mcpu=mvp -Xlinker -mllvm -Xlinker -mattr=-bulk-memory,-sign-ext,-nontrapping-fptoint

SRCS := src/lut.c3 src/pulsar.c3 src/formant.c3 src/main.c3
SHIMS := ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) $(SHIMS) Makefile
	rm -rf obj llvm
	$(C3C) compile-only --target wasm32 --use-stdlib=no --single-module=yes --warn-builtin=no --emit-llvm -O3 $(SRCS)
	$(CC) $(CFLAGS) $(LDFLAGS) llvm/wasm32/*.ll $(SHIMS) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf obj llvm $(TARGET)
