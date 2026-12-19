CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
CJSON_DIR := ../../../../vendor/cJSON
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
          -mmutable-globals -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM -DXXH_NO_STDLIB \
          -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(CJSON_DIR) -I$(XXH_DIR)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/cJSON.o obj/xxhash.o \
        obj/elt_builder.o obj/tower_sim.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cJSON.o: $(CJSON_DIR)/cJSON.c $(CJSON_DIR)/cJSON.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-sign-compare -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c $(XXH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/elt_builder.o: src/elt_builder.c src/cat_model.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/tower_sim.o: src/tower_sim.c src/cat_model.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/cat_model.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
