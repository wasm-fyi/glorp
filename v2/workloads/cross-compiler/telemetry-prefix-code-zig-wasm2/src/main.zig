var weights: [128]i32 = @splat(0);
var parent_node: [128]i32 = @splat(0);
var left_child: [128]i32 = @splat(0);
var right_child: [128]i32 = @splat(0);
var active: [128]i32 = @splat(0);
var path_bits: [64]i32 = @splat(0);
var symbols: [1024]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&active, 0);
    @memset(&weights, 0);
    @memset(&parent_node, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var segment: i32 = 0;
  while (segment < 30) {
    resetWorkingSet();
    var i: i32 = 128;
    i = 0;
    while (i < 1024) {
      var symbol: i32 = @rem((((i * 71) + (segment * 17)) + (@divTrunc(i, 19) * 13)), 64);
      if (@rem(i, 7) < 4) {
        symbol = @rem((((i * 3) + (segment * 11)) + (@divTrunc(i, 13) * 17)), 19);
      }
      symbols[@intCast(i)] = symbol;
      weights[@intCast(symbol)] = weights[@intCast(symbol)] + 1;
      active[@intCast(symbol)] = 1;
      i = i + 1;
    }
    var used: i32 = 64;
    var creating: i32 = 1;
    var root: i32 = 0;
    while (creating > 0) {
      var first: i32 = 128;
      var second: i32 = 128;
      var first_cost: i32 = 2048;
      var second_cost: i32 = 2048;
      i = 0;
      while (i < used) {
        if (active[@intCast(i)] == 1) {
          const cost: i32 = weights[@intCast(i)];
          if (cost < first_cost) {
            second_cost = first_cost;
            second = first;
            first_cost = cost;
            first = i;
          } else if (cost < second_cost) {
            second_cost = cost;
            second = i;
          }
        }
        i = i + 1;
      }
      if (second == 128) {
        creating = 0;
        root = first;
      } else {
        weights[@intCast(used)] = first_cost + second_cost;
        parent_node[@intCast(first)] = used;
        parent_node[@intCast(second)] = used;
        left_child[@intCast(used)] = first;
        right_child[@intCast(used)] = second;
        active[@intCast(first)] = 0;
        active[@intCast(second)] = 0;
        active[@intCast(used)] = 1;
        used = used + 1;
      }
    }
    var bit_count: i32 = 0;
    i = 0;
    while (i < 1024) {
      const symbol: i32 = symbols[@intCast(i)];
      var depth: i32 = 0;
      var node_id: i32 = symbol;
      while (node_id != root) {
        const parent: i32 = parent_node[@intCast(node_id)];
        var branch: i32 = 0;
        if (right_child[@intCast(parent)] == node_id) {
          branch = 1;
        }
        path_bits[@intCast(depth)] = branch;
        depth = depth + 1;
        node_id = parent;
      }
      bit_count = bit_count + depth;
      node_id = root;
      while (depth > 0) {
        depth = depth - 1;
        if (path_bits[@intCast(depth)] == 0) {
          node_id = left_child[@intCast(node_id)];
        } else {
          node_id = right_child[@intCast(node_id)];
        }
      }
      digest = mix(digest, node_id);
      i = i + 1;
    }
    digest = mix(digest, bit_count);
    segment = segment + 1;
  }
  return digest;
}
