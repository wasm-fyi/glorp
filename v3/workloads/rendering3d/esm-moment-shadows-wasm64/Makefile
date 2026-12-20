CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -Oz -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib -fno-builtin \
	-DGLORP_HEAP_BYTES=4194304 -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include

OBJS := \
	obj/shadow_map.o \
	obj/hamburger.o \
	obj/main.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/shadow_map.o: src/shadow_map.c src/msm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/hamburger.o: src/hamburger.c src/msm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/msm.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
