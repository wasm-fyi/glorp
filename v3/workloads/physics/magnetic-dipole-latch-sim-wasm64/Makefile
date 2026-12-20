CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 -DGLORP_HEAP_BYTES=262144u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --lto-O3 --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/dipole_simd.o \
	obj/rigid6dof.o \
	obj/scenes.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/dipole_simd.o: src/dipole_simd.c src/dipole.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/rigid6dof.o: src/rigid6dof.c src/dipole.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/scenes.o: src/scenes.c src/dipole.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/dipole.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
