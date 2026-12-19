CC := /opt/homebrew/opt/llvm/bin/clang

CFLAGS := --target=wasm32 -O2 -std=c11 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib \
          -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
          -I../../../../vendor/stb -Wall -Wextra -Werror

SHIM_FLAGS := --target=wasm32 -O2 -std=c11 -msimd128 -mrelaxed-simd -mbulk-memory \
              -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib \
              -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SHIM_OBJS := glorp_shim.o glorp_math_fmt.o
APP_OBJS := pyramid.o extrema.o descriptor.o main.o

.PHONY: all clean

all: out.wasm

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(SHIM_FLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(SHIM_FLAGS) -c $< -o $@

%.o: src/%.c src/sift.h
	$(CC) $(CFLAGS) -c $< -o $@

out.wasm: $(SHIM_OBJS) $(APP_OBJS)
	$(CC) $(SHIM_FLAGS) $(LDFLAGS) $(SHIM_OBJS) $(APP_OBJS) -o $@
	rm -f $(SHIM_OBJS) $(APP_OBJS)

clean:
	rm -f $(SHIM_OBJS) $(APP_OBJS) out.wasm
