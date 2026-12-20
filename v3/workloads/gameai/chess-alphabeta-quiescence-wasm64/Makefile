C3C := c3c
OPT := /opt/homebrew/opt/llvm/bin/opt
LLC := /opt/homebrew/opt/llvm/bin/llc
WASM_LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm64 --use-stdlib=no --single-module=yes --emit-llvm -O3
SRCS := src/types.c3 src/attacks.c3 src/board.c3 src/movegen.c3 src/eval.c3 src/tt.c3 src/search.c3 src/positions.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(OPT) -O3 -mtriple=wasm64-unknown-unknown -mcpu=mvp llvm/wasm64/*.ll -o llvm/opt.bc
	$(LLC) -O3 -mtriple=wasm64-unknown-unknown -mcpu=mvp -filetype=obj llvm/opt.bc -o llvm/out.o
	$(WASM_LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) llvm/out.o
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
