CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -Os -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 -DGLORP_HEAP_BYTES=262144u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/simd_contact.o \
	obj/rigid_solver.o \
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

obj/simd_contact.o: src/simd_contact.c src/friction.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/rigid_solver.o: src/rigid_solver.c src/friction.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/scenes.o: src/scenes.c src/friction.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/friction.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
