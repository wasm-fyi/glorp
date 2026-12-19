CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mtail-call \
          -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=16777216u \
          -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/lidar_sim.o obj/curvature.o obj/kdtree64.o obj/odom_solver.o obj/main.o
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

obj/lidar_sim.o: src/lidar_sim.c src/lidar_sim.h src/loam_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/curvature.o: src/curvature.c src/curvature.h src/loam_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kdtree64.o: src/kdtree64.c src/kdtree64.h src/loam_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/odom_solver.o: src/odom_solver.c src/odom_solver.h src/kdtree64.h src/loam_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/loam_types.h src/lidar_sim.h src/curvature.h src/kdtree64.h src/odom_solver.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
