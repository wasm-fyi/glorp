CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
YYJSON_DIR := ../../../../vendor/yyjson/src
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(YYJSON_DIR) -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_UTILS=1 -DYYJSON_DISABLE_FAST_FP_CONV=1 -DXXH_NO_STDLIB -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0
FILE_STUBS := '-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' '-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG -std=c11 $(INCLUDES) $(DEFINES) $(FILE_STUBS)

LDFLAGS := --no-entry --export=benchmark -z stack-size=262144 --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/yyjson.o \
	obj/xxhash.o \
	obj/jq_parser.o \
	obj/jq_eval.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/yyjson.o: $(YYJSON_DIR)/yyjson.c $(YYJSON_DIR)/yyjson.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/jq_parser.o: src/jq_parser.c src/jq.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $< -o $@

obj/jq_eval.o: src/jq_eval.c src/jq.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $< -o $@

obj/main.o: src/main.c src/jq.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
