CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -std=c11 -mtail-call -msimd128 -mrelaxed-simd \
          -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mmultivalue -mreference-types -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

SRC_CFLAGS := $(CFLAGS) -Wall -Wextra -Werror
LIB_CFLAGS := $(CFLAGS) -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/lu_eta.o obj/pricing_ratio.o obj/simplex_core.o \
        obj/netlib_bench.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(LIB_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(LIB_CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(LIB_CFLAGS) -c $< -o $@

obj/lu_eta.o: src/lu_eta.c src/lp.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/pricing_ratio.o: src/pricing_ratio.c src/lp.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/simplex_core.o: src/simplex_core.c src/lp.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/netlib_bench.o: src/netlib_bench.c src/lp.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/lp.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
