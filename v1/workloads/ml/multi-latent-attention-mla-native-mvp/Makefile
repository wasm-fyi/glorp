ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-entry-point
TARGET := out.wasm
SRCS := src/config.odin src/math_simd.odin src/weights.odin src/kv_cache.odin src/mla.odin src/ffn.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
