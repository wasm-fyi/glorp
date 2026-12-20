CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/models.o obj/leapfrog.o obj/nuts.o obj/diagnostics.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/models.o: src/models.c src/hmc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/leapfrog.o: src/leapfrog.c src/hmc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/nuts.o: src/nuts.c src/hmc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/diagnostics.o: src/diagnostics.c src/hmc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/hmc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
