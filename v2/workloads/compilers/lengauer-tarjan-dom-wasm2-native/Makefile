CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -flto -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/cfg.o obj/lt_dom.o obj/verify_dom.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cfg.o: src/cfg.c src/cfg.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/lt_dom.o: src/lt_dom.c src/cfg.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/verify_dom.o: src/verify_dom.c src/cfg.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/cfg.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
