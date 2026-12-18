C3C := c3c
OPT := /opt/homebrew/opt/llvm/bin/opt
LLC := /opt/homebrew/opt/llvm/bin/llc
WASM_LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=no --emit-llvm -O2
SRCS := src/mem.c3 src/object.c3 src/collections.c3 src/frame.c3 src/ceval.c3 src/programs.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	mkdir -p obj/mvp
	for f in llvm/wasm32/*.ll; do \
		base=$$(basename "$$f" .ll); \
		$(OPT) -O2 -mtriple=wasm32-unknown-unknown -mcpu=mvp "$$f" -o "obj/mvp/$$base.bc"; \
		$(LLC) -O2 -mtriple=wasm32-unknown-unknown -mcpu=mvp -filetype=obj "obj/mvp/$$base.bc" -o "obj/mvp/$$base.o"; \
	done
	$(WASM_LD) --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) obj/mvp/*.o
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
