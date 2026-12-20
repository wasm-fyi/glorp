CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp -fno-builtin -nostdlib -Wall -Wextra -Werror \
          -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SHIM_SRCS := ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
SRCS := src/main.c src/fpc.c src/datasets.c $(SHIM_SRCS)
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/fpc.h src/datasets.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $(TARGET)

clean:
	rm -f $(TARGET)
