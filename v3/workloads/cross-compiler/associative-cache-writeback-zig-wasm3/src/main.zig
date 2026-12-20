var tags: [256]i32 = @splat(0);
var dirty: [256]i32 = @splat(0);
var ages: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var trace_id: i32 = 0;
  while (trace_id < 32) {
    var line: i32 = 0;
    while (line < 256) {
      tags[@intCast(line)] = (-1);
      dirty[@intCast(line)] = 0;
      line = line + 1;
    }
    var set_id: i32 = 0;
    while (set_id < 64) {
      ages[@intCast(set_id)] = 0;
      set_id = set_id + 1;
    }
    var misses: i32 = 0;
    var flushes: i32 = 0;
    var request: i32 = 0;
    while (request < 12288) {
      const row: i32 = @divTrunc(request, 192);
      const col: i32 = @rem(request, 192);
      var address: i32 = (((@rem(row, 12) * 193) + (@divTrunc(col, 24) * 31)) + (trace_id * 17)) * 64;
      if (@rem(col, 7) < 3) {
        address = @rem((((row * 97) + (col * 83)) + (trace_id * 61)), 4096) * 64;
      }
      const block: i32 = @divTrunc(address, 64);
      set_id = @rem(block, 64);
      const tag: i32 = @divTrunc(block, 64);
      const based: i32 = 4 * set_id;
      var selected: i32 = 4;
      var way: i32 = 0;
      while (way < 4) {
        if (tags[@intCast((based + way))] == tag) {
          selected = way;
        }
        way = way + 1;
      }
      const state: i32 = ages[@intCast(set_id)];
      var root_bit: i32 = @rem(state, 2);
      var left_bit: i32 = @rem(@divTrunc(state, 2), 2);
      var right_bit: i32 = @divTrunc(state, 4);
      if (selected == 4) {
        misses = misses + 1;
        selected = left_bit;
        if (root_bit == 1) {
          selected = 2 + right_bit;
        }
        way = 4;
        while (way > 0) {
          way = way - 1;
          if (tags[@intCast((based + way))] < 0) {
            selected = way;
          }
        }
        line = based + selected;
        flushes = flushes + dirty[@intCast(line)];
        tags[@intCast(line)] = tag;
        dirty[@intCast(line)] = 0;
      }
      line = based + selected;
      if (@rem(((row + (3 * col)) + trace_id), 13) < 4) {
        dirty[@intCast(line)] = 1;
      }
      if (selected < 2) {
        root_bit = 1;
        left_bit = 1 - selected;
      } else {
        root_bit = 0;
        right_bit = 3 - selected;
      }
      ages[@intCast(set_id)] = (root_bit + (2 * left_bit)) + (4 * right_bit);
      if (@rem(request, 199) == 0) {
        digest = mix(digest, misses);
        digest = mix(digest, flushes);
      }
      request = request + 1;
    }
    digest = mix(digest, misses);
    digest = mix(digest, flushes);
    trace_id = trace_id + 1;
  }
  return digest;
}
