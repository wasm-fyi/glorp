CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/scene_synth.o \
	obj/census_cost.o \
	obj/sgm_simd.o \
	obj/triangulate_dlt.o \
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

obj/scene_synth.o: src/scene_synth.c src/stereo.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/census_cost.o: src/census_cost.c src/stereo.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sgm_simd.o: src/sgm_simd.c src/stereo.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/triangulate_dlt.o: src/triangulate_dlt.c src/stereo.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/stereo.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
