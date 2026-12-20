CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
VENDOR_STB := ../../../../vendor/stb

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_STB)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u

CFLAGS := --target=wasm64 -O2 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/scene.o \
	obj/guidance.o \
	obj/solver.o \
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

obj/scene.o: src/scene.c src/poisson.h $(VENDOR_STB)/stb_perlin.h | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/guidance.o: src/guidance.c src/poisson.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/solver.o: src/solver.c src/poisson.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/poisson.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
