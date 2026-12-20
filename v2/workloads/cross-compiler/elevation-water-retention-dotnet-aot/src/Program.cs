using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
    private static readonly int[] heights = new int[1792];
    private static readonly int[] levels = new int[1792];
    private static readonly int[] heap_cell = new int[1792];
    private static readonly int[] heap_level = new int[1792];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var storm = 0;
      while (storm < 16) {
        var used = 0;
        var cell = 0;
        while (cell < 1792) {
          var x = cell % 56;
          var y = cell / 56;
          var height = 30 + (x * 37 + y * 19 + storm * 31) % 35;
          height = height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107;
          heights[cell] = height;
          levels[cell] = 0;
          if (x == 0 || x == 55 || y == 0 || y == 31) {
            levels[cell] = height;
            var slot = used;
            var sorting = 1;
            while (slot > 0 && sorting > 0) {
              var parent = (slot - 1) / 2;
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
          var height_2 = heap_level[0];
          used = used - 1;
          var replacement = heap_cell[used];
          var priority = heap_level[used];
          var slot_2 = 0;
          var sorting_2 = 1;
          while (sorting_2 > 0) {
            var child = slot_2 * 2 + 1;
            if (child >= used) {
              sorting_2 = 0;
            } else {
              if (child + 1 < used) {
                if (heap_level[child + 1] < heap_level[child]) {
                  child = child + 1;
                }
              }
              if (heap_level[child] < priority) {
                heap_level[slot_2] = heap_level[child];
                heap_cell[slot_2] = heap_cell[child];
                slot_2 = child;
              } else {
                sorting_2 = 0;
              }
            }
          }
          heap_level[slot_2] = priority;
          heap_cell[slot_2] = replacement;
          var direction = 0;
          while (direction < 4) {
            var neighbor = cell;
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
              var cap = heights[neighbor];
              if (cap < height_2) {
                cap = height_2;
              }
              levels[neighbor] = cap;
              slot_2 = used;
              sorting_2 = 1;
              while (slot_2 > 0 && sorting_2 > 0) {
                var parent_2 = (slot_2 - 1) / 2;
                if (heap_level[parent_2] > cap) {
                  heap_level[slot_2] = heap_level[parent_2];
                  heap_cell[slot_2] = heap_cell[parent_2];
                  slot_2 = parent_2;
                } else {
                  sorting_2 = 0;
                }
              }
              heap_level[slot_2] = cap;
              heap_cell[slot_2] = neighbor;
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

    public static int Main() => Reconcile();
}
