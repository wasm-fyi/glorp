CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=1048576u -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections \
	-Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/lp2d.o \
	obj/orca_sim.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/lp2d.o: src/lp2d.c src/orca.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/orca_sim.o: src/orca_sim.c src/orca.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/orca.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
