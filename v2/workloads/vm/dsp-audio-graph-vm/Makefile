CC := /opt/homebrew/opt/llvm@18/bin/clang
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -DNDEBUG $(INCLUDES) $(DEFINES)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/kiss_fft.o \
	obj/kiss_fftr.o \
	obj/dsp_nodes.o \
	obj/graph_vm.o \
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

obj/kiss_fft.o: $(KISSFFT_DIR)/kiss_fft.c $(KISSFFT_DIR)/kiss_fft.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/kiss_fftr.o: $(KISSFFT_DIR)/kiss_fftr.c $(KISSFFT_DIR)/kiss_fftr.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/dsp_nodes.o: src/dsp_nodes.c src/dsp_nodes.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/graph_vm.o: src/graph_vm.c src/graph_vm.h src/dsp_nodes.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/graph_vm.h src/dsp_nodes.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
