CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp -fno-builtin -nostdlib \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include
VENDOR_CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter
SRC_CFLAGS := $(COMMON_FLAGS) -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/nurbs.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/nurbs.o: src/nurbs.c src/nurbs.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/nurbs.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
