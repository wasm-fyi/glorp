ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint -o:aggressive -no-bounds-check -no-entry-point
TARGET := out.wasm
SRCS := src/math3d.odin src/kdtree.odin src/covariance.odin src/gicp.odin src/scene.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
