ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-bounds-check -no-entry-point
TARGET := out.wasm
SRCS := src/types.odin src/timetable.odin src/theta_tree.odin src/solver.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
