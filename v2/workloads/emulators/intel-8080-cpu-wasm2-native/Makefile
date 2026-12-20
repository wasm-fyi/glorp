CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=262144 -I$(SHIM_DIR) -I$(SHIM_DIR)/include
SRC_CFLAGS := $(COMMON_FLAGS) -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --strip-all

OBJS := obj/i8080.o obj/rom.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/i8080.o: src/i8080.c src/i8080.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/rom.o: src/rom.c src/rom.h src/i8080.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/i8080.h src/rom.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(COMMON_FLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(COMMON_FLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
