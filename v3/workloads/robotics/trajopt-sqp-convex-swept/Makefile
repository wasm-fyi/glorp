CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=16777216u \
          -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/kinematics.o obj/gjk_epa.o obj/qp_solver.o obj/sqp_planner.o obj/main.o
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

obj/kinematics.o: src/kinematics.c src/kinematics.h src/trajopt_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/gjk_epa.o: src/gjk_epa.c src/gjk_epa.h src/trajopt_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/qp_solver.o: src/qp_solver.c src/qp_solver.h src/trajopt_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sqp_planner.o: src/sqp_planner.c src/sqp_planner.h src/kinematics.h src/gjk_epa.h src/qp_solver.h src/trajopt_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/trajopt_types.h src/kinematics.h src/sqp_planner.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
