CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
CFLAGS := --target=wasm32 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=65536 -Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

OBJS := obj/shake256.o obj/gf448.o obj/ed448.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/shake256.o: src/shake256.c src/shake256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/gf448.o: src/gf448.c src/gf448.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ed448.o: src/ed448.c src/ed448.h src/gf448.h src/shake256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/ed448.h src/gf448.h src/shake256.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
