CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mtail-call \
          -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=8388608u \
          -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/sdf3d.o obj/kinematics.o obj/chomp_opt.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_DIR)/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sdf3d.o: src/sdf3d.c src/chomp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kinematics.o: src/kinematics.c src/chomp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/chomp_opt.o: src/chomp_opt.c src/chomp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/chomp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
