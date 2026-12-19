CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

LDFLAGS := --no-entry --export=benchmark --export-memory --gc-sections --strip-all

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
          obj/density.o obj/voronoi.o obj/kdtree.o obj/tsp2opt.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/density.o: src/density.c src/tsp_art.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/voronoi.o: src/voronoi.c src/tsp_art.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/kdtree.o: src/kdtree.c src/tsp_art.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/tsp2opt.o: src/tsp2opt.c src/tsp_art.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/tsp_art.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(C_OBJS)
	$(LD) $(LDFLAGS) $(C_OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
