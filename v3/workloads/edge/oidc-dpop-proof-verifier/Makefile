CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
YYJSON_DIR := ../../../../vendor/yyjson/src
MONO_DIR := ../../../../vendor/monocypher/src
PHR_DIR := ../../../../vendor/picohttpparser

CFLAGS := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=2097152u -DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_FAST_FP_CONVERSION=1 \
	-Isrc -Isrc/include -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-I$(YYJSON_DIR) -I$(MONO_DIR) -I$(MONO_DIR)/optional -I$(PHR_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/yyjson.o obj/monocypher.o \
	obj/monocypher-ed25519.o obj/picohttpparser.o obj/sha256.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

YYJSON_FLAGS := -DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_UTILS=1 -DYYJSON_DISABLE_FAST_FP_CONV=1 \
	'-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' \
	'-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

obj/yyjson.o: $(YYJSON_DIR)/yyjson.c | obj
	$(CC) $(CFLAGS) $(YYJSON_FLAGS) -Wno-unused-parameter -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/monocypher-ed25519.o: $(MONO_DIR)/optional/monocypher-ed25519.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/picohttpparser.o: $(PHR_DIR)/picohttpparser.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sha256.o: src/sha256.c src/dpop.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/dpop.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/dpop_exn.wasm: src/dpop_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/dpop_exn.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/dpop_exn.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
