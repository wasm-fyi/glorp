ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint,reference-types,multivalue -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/math.odin src/scene.odin src/bvh.odin src/bsdf.odin src/integrator.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
