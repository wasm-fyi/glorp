CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -std=c11 \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-DGLORP_HEAP_BYTES=16777216 \
	-Wall -Wextra -Werror

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := glorp_shim.o sparse_graph.o amd_order.o symbolic_chol.o main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

sparse_graph.o: src/sparse_graph.c src/sparse_graph.h
	$(CC) $(CFLAGS) -c $< -o $@

amd_order.o: src/amd_order.c src/amd_order.h src/sparse_graph.h
	$(CC) $(CFLAGS) -c $< -o $@

symbolic_chol.o: src/symbolic_chol.c src/symbolic_chol.h src/sparse_graph.h
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.c src/sparse_graph.h src/amd_order.h src/symbolic_chol.h
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
