C3C := c3c
CLANG := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -Oz
CFLAGS := --target=wasm32 -Oz -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmultivalue -mmutable-globals -nostdlib -c
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/nanbox.c3 src/cap_table.c3 src/vm.c3 src/corpus.c3 src/main.c3
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/externref_table.c Makefile
	rm -rf obj llvm
	mkdir -p obj
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CLANG) $(CFLAGS) -x ir llvm/wasm32/*.ll -o obj/c3_out.o
	$(CLANG) $(CFLAGS) src/externref_table.c -o obj/externref_table.o
	$(LD) $(LDFLAGS) obj/c3_out.o obj/externref_table.o -o $(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals -Oz $(TARGET) -o $(TARGET)
	rm -rf obj llvm

clean:
	rm -rf $(TARGET) obj llvm
