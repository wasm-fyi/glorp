ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/morton.odin src/radix_sort.odin src/lbvh.odin src/bvh_query.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
