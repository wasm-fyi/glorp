CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -mcpu=mvp -mno-simd128 -mno-relaxed-simd -I../../../../vendor/SIMDe -O3 -flto \
	-mnontrapping-fptoint \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152 \
	-Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := --target=wasm32 -mcpu=mvp -mno-simd128 -mno-relaxed-simd -I../../../../vendor/SIMDe -O3 -flto -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := obj/hull.o obj/gjk.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/hull.o: src/hull.c src/hull.h src/vec_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/gjk.o: src/gjk.c src/gjk.h src/hull.h src/vec_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/gjk.h src/hull.h src/vec_simd.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
