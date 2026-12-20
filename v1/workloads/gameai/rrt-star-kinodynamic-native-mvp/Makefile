ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-entry-point
TARGET := out.wasm
SRCS := src/math.odin src/world.odin src/kdtree.odin src/rrt_star.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src -path-prefix-map:"$(CURDIR)"=. $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
