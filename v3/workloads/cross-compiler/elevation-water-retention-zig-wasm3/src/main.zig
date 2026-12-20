var heights: [1792]i32 = @splat(0);
var levels: [1792]i32 = @splat(0);
var heap_cell: [1792]i32 = @splat(0);
var heap_level: [1792]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var storm: i32 = 0;
  while (storm < 16) {
    var used: i32 = 0;
    var cell: i32 = 0;
    while (cell < 1792) {
      const x: i32 = @rem(cell, 56);
      const y: i32 = @divTrunc(cell, 56);
      var height: i32 = 30 + @rem((((x * 37) + (y * 19)) + (storm * 31)), 35);
      height = height + @rem((((@divTrunc(x, 7) * @divTrunc(y, 5)) * 19) + (storm * 13)), 107);
      heights[@intCast(cell)] = height;
      levels[@intCast(cell)] = 0;
      if ((x == 0 or x == 55 or y == 0 or y == 31)) {
        levels[@intCast(cell)] = height;
        var slot: i32 = used;
        var sorting: i32 = 1;
        while ((slot > 0 and sorting > 0)) {
          const parent: i32 = @divTrunc((slot - 1), 2);
          if (heap_level[@intCast(parent)] > height) {
            heap_level[@intCast(slot)] = heap_level[@intCast(parent)];
            heap_cell[@intCast(slot)] = heap_cell[@intCast(parent)];
            slot = parent;
          } else {
            sorting = 0;
          }
        }
        heap_level[@intCast(slot)] = height;
        heap_cell[@intCast(slot)] = cell;
        used = used + 1;
      }
      cell = cell + 1;
    }
    while (used > 0) {
      cell = heap_cell[@intCast(0)];
      const height: i32 = heap_level[@intCast(0)];
      used = used - 1;
      const replacement: i32 = heap_cell[@intCast(used)];
      const priority: i32 = heap_level[@intCast(used)];
      var slot: i32 = 0;
      var sorting: i32 = 1;
      while (sorting > 0) {
        var child: i32 = (slot * 2) + 1;
        if (child >= used) {
          sorting = 0;
        } else {
          if ((child + 1) < used) {
            if (heap_level[@intCast((child + 1))] < heap_level[@intCast(child)]) {
              child = child + 1;
            }
          }
          if (heap_level[@intCast(child)] < priority) {
            heap_level[@intCast(slot)] = heap_level[@intCast(child)];
            heap_cell[@intCast(slot)] = heap_cell[@intCast(child)];
            slot = child;
          } else {
            sorting = 0;
          }
        }
      }
      heap_level[@intCast(slot)] = priority;
      heap_cell[@intCast(slot)] = replacement;
      var direction: i32 = 0;
      while (direction < 4) {
        var neighbor: i32 = cell;
        if ((direction == 0 and @rem(cell, 56) > 0)) {
          neighbor = cell - 1;
        } else if ((direction == 1 and @rem(cell, 56) < 55)) {
          neighbor = cell + 1;
        } else if ((direction == 2 and cell >= 56)) {
          neighbor = cell - 56;
        } else if ((direction == 3 and cell < 1736)) {
          neighbor = cell + 56;
        }
        if (levels[@intCast(neighbor)] == 0) {
          var cap: i32 = heights[@intCast(neighbor)];
          if (cap < height) {
            cap = height;
          }
          levels[@intCast(neighbor)] = cap;
          slot = used;
          sorting = 1;
          while ((slot > 0 and sorting > 0)) {
            const parent: i32 = @divTrunc((slot - 1), 2);
            if (heap_level[@intCast(parent)] > cap) {
              heap_level[@intCast(slot)] = heap_level[@intCast(parent)];
              heap_cell[@intCast(slot)] = heap_cell[@intCast(parent)];
              slot = parent;
            } else {
              sorting = 0;
            }
          }
          heap_level[@intCast(slot)] = cap;
          heap_cell[@intCast(slot)] = neighbor;
          used = used + 1;
        }
        direction = direction + 1;
      }
    }
    cell = 0;
    while (cell < 1792) {
      digest = mix(digest, (levels[@intCast(cell)] - heights[@intCast(cell)]));
      cell = cell + 1;
    }
    storm = storm + 1;
  }
  return digest;
}
