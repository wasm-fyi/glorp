var children: [131072]i32 = @splat(0);
var counts: [8192]i32 = @splat(0);
var letters: [15]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&children, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var depot: i32 = 0;
  while (depot < 12) {
    resetWorkingSet();
    var pos: i32 = 131072;
    var item: i32 = 0;
    var next_node: i32 = 1;
    while (item < 512) {
      const length: i32 = 5 + @rem(((item * 17) + depot), 8);
      pos = 0;
      while (pos < length) {
        var symbol: i32 = @rem(((((@divTrunc(item, 11) * (pos + 7)) * 13) + (item * (19 + pos))) + (depot * 5)), 16);
        if (pos < 3) {
          symbol = @rem(((@divTrunc(item, 19) * (pos + 7)) + (depot * 3)), 16);
        }
        letters[@intCast(pos)] = symbol;
        pos = pos + 1;
      }
      var node_id: i32 = 0;
      pos = 0;
      while (pos < length) {
        const edge: i32 = (node_id * 16) + letters[@intCast(pos)];
        var child: i32 = children[@intCast(edge)];
        if (child == 0) {
          child = next_node;
          next_node = next_node + 1;
          children[@intCast(edge)] = child;
          counts[@intCast(child)] = 0;
        }
        counts[@intCast(child)] = counts[@intCast(child)] + 1;
        node_id = child;
        pos = pos + 1;
      }
      node_id = 0;
      pos = 0;
      while (pos < (length - 2)) {
        node_id = children[@intCast(((node_id * 16) + letters[@intCast(pos)]))];
        digest = mix(digest, counts[@intCast(node_id)]);
        pos = pos + 1;
      }
      item = item + 1;
    }
    digest = mix(digest, next_node);
    depot = depot + 1;
  }
  return digest;
}
