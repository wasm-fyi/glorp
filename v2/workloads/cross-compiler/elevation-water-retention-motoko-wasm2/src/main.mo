import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
let heights = Prim.Array_init<Int32>(1792, 0);
let levels = Prim.Array_init<Int32>(1792, 0);
let heap_cell = Prim.Array_init<Int32>(1792, 0);
let heap_level = Prim.Array_init<Int32>(1792, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var storm : Int32 = 0;
  while (storm < 16) {
    var used : Int32 = 0;
    var cell : Int32 = 0;
    while (cell < 1792) {
      var x : Int32 = cell % 56;
      var y : Int32 = cell / 56;
      var height : Int32 = 30 + (x * 37 + y * 19 + storm * 31) % 35;
      height := height + ((x / 7) * (y / 5) * 19 + storm * 13) % 107;
      heights[toIndex(cell)] := height;
      levels[toIndex(cell)] := 0;
      if (x == 0 or x == 55 or y == 0 or y == 31) {
        levels[toIndex(cell)] := height;
        var slot : Int32 = used;
        var sorting : Int32 = 1;
        while (slot > 0 and sorting > 0) {
          var parent : Int32 = (slot - 1) / 2;
          if (heap_level[toIndex(parent)] > height) {
            heap_level[toIndex(slot)] := heap_level[toIndex(parent)];
            heap_cell[toIndex(slot)] := heap_cell[toIndex(parent)];
            slot := parent;
          } else {
            sorting := 0;
          };
        };
        heap_level[toIndex(slot)] := height;
        heap_cell[toIndex(slot)] := cell;
        used := used + 1;
      };
      cell := cell + 1;
    };
    while (used > 0) {
      cell := heap_cell[toIndex(0)];
      var height : Int32 = heap_level[toIndex(0)];
      used := used - 1;
      var replacement : Int32 = heap_cell[toIndex(used)];
      var priority : Int32 = heap_level[toIndex(used)];
      var slot : Int32 = 0;
      var sorting : Int32 = 1;
      while (sorting > 0) {
        var child : Int32 = slot * 2 + 1;
        if (child >= used) {
          sorting := 0;
        } else {
          if (child + 1 < used) {
            if (heap_level[toIndex(child + 1)] < heap_level[toIndex(child)]) {
              child := child + 1;
            };
          };
          if (heap_level[toIndex(child)] < priority) {
            heap_level[toIndex(slot)] := heap_level[toIndex(child)];
            heap_cell[toIndex(slot)] := heap_cell[toIndex(child)];
            slot := child;
          } else {
            sorting := 0;
          };
        };
      };
      heap_level[toIndex(slot)] := priority;
      heap_cell[toIndex(slot)] := replacement;
      var direction : Int32 = 0;
      while (direction < 4) {
        var neighbor : Int32 = cell;
        if (direction == 0 and cell % 56 > 0) {
          neighbor := cell - 1;
        } else if (direction == 1 and cell % 56 < 55) {
          neighbor := cell + 1;
        } else if (direction == 2 and cell >= 56) {
          neighbor := cell - 56;
        } else if (direction == 3 and cell < 1736) {
          neighbor := cell + 56;
        };
        if (levels[toIndex(neighbor)] == 0) {
          var cap : Int32 = heights[toIndex(neighbor)];
          if (cap < height) {
            cap := height;
          };
          levels[toIndex(neighbor)] := cap;
          slot := used;
          sorting := 1;
          while (slot > 0 and sorting > 0) {
            var parent : Int32 = (slot - 1) / 2;
            if (heap_level[toIndex(parent)] > cap) {
              heap_level[toIndex(slot)] := heap_level[toIndex(parent)];
              heap_cell[toIndex(slot)] := heap_cell[toIndex(parent)];
              slot := parent;
            } else {
              sorting := 0;
            };
          };
          heap_level[toIndex(slot)] := cap;
          heap_cell[toIndex(slot)] := neighbor;
          used := used + 1;
        };
        direction := direction + 1;
      };
    };
    cell := 0;
    while (cell < 1792) {
      digest := mix(digest, levels[toIndex(cell)] - heights[toIndex(cell)]);
      cell := cell + 1;
    };
    storm := storm + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
