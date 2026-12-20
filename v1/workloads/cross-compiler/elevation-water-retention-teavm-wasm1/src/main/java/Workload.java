import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
  private static final int[] heights = new int[1792];
  private static final int[] levels = new int[1792];
  private static final int[] heap_cell = new int[1792];
  private static final int[] heap_level = new int[1792];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int storm = 0;
    while (storm < 16) {
      int used = 0;
      int cell = 0;
      while (cell < 1792) {
        int x = cell % 56;
        int y = cell / 56;
        int height = 30 + (x * 37 + y * 19 + storm * 31) % 35;
        height = height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107;
        heights[cell] = height;
        levels[cell] = 0;
        if (x == 0 || x == 55 || y == 0 || y == 31) {
          levels[cell] = height;
          int slot = used;
          int sorting = 1;
          while (slot > 0 && sorting > 0) {
            int parent = (slot - 1) / 2;
            if (heap_level[parent] > height) {
              heap_level[slot] = heap_level[parent];
              heap_cell[slot] = heap_cell[parent];
              slot = parent;
            } else {
              sorting = 0;
            }
          }
          heap_level[slot] = height;
          heap_cell[slot] = cell;
          used = used + 1;
        }
        cell = cell + 1;
      }
      while (used > 0) {
        cell = heap_cell[0];
        int height = heap_level[0];
        used = used - 1;
        int replacement = heap_cell[used];
        int priority = heap_level[used];
        int slot = 0;
        int sorting = 1;
        while (sorting > 0) {
          int child = slot * 2 + 1;
          if (child >= used) {
            sorting = 0;
          } else {
            if (child + 1 < used) {
              if (heap_level[child + 1] < heap_level[child]) {
                child = child + 1;
              }
            }
            if (heap_level[child] < priority) {
              heap_level[slot] = heap_level[child];
              heap_cell[slot] = heap_cell[child];
              slot = child;
            } else {
              sorting = 0;
            }
          }
        }
        heap_level[slot] = priority;
        heap_cell[slot] = replacement;
        int direction = 0;
        while (direction < 4) {
          int neighbor = cell;
          if (direction == 0 && cell % 56 > 0) {
            neighbor = cell - 1;
          } else if (direction == 1 && cell % 56 < 55) {
            neighbor = cell + 1;
          } else if (direction == 2 && cell >= 56) {
            neighbor = cell - 56;
          } else if (direction == 3 && cell < 1736) {
            neighbor = cell + 56;
          }
          if (levels[neighbor] == 0) {
            int cap = heights[neighbor];
            if (cap < height) {
              cap = height;
            }
            levels[neighbor] = cap;
            slot = used;
            sorting = 1;
            while (slot > 0 && sorting > 0) {
              int parent = (slot - 1) / 2;
              if (heap_level[parent] > cap) {
                heap_level[slot] = heap_level[parent];
                heap_cell[slot] = heap_cell[parent];
                slot = parent;
              } else {
                sorting = 0;
              }
            }
            heap_level[slot] = cap;
            heap_cell[slot] = neighbor;
            used = used + 1;
          }
          direction = direction + 1;
        }
      }
      cell = 0;
      while (cell < 1792) {
        digest = mix(digest, levels[cell] - heights[cell]);
        cell = cell + 1;
      }
      storm = storm + 1;
    }
    return digest;
  }
}
