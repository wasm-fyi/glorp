var branch_zero: [8192]i32 = @splat(0);
var branch_one: [8192]i32 = @splat(0);
var gateway: [8192]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var zone: i32 = 0;
  while (zone < 32) {
    var index: i32 = 0;
    while (index < 8192) {
      branch_zero[@intCast(index)] = 0;
      branch_one[@intCast(index)] = 0;
      gateway[@intCast(index)] = 0;
      index = index + 1;
    }
    var next_node: i32 = 2;
    var entry_id: i32 = 0;
    while (entry_id < 432) {
      const address: i32 = @rem((((entry_id * 9337) + (@divTrunc(entry_id, 17) * 9871)) + (zone * 9677)), 65536);
      const length: i32 = 3 + @rem((((entry_id * 37) + (@divTrunc(entry_id, 23) * 19)) + (zone * 13)), 14);
      var cursor: i32 = 1;
      var power: i32 = 32768;
      var depth: i32 = 0;
      while (depth < length) {
        const bit: i32 = @rem(@divTrunc(address, power), 2);
        var child: i32 = branch_zero[@intCast(cursor)];
        if (bit == 1) {
          child = branch_one[@intCast(cursor)];
        }
        if (child == 0) {
          child = next_node;
          next_node = next_node + 1;
          if (bit == 0) {
            branch_zero[@intCast(cursor)] = child;
          } else {
            branch_one[@intCast(cursor)] = child;
          }
        }
        cursor = child;
        power = @divTrunc(power, 2);
        depth = depth + 1;
      }
      gateway[@intCast(cursor)] = 1 + @rem(((entry_id * 113) + (zone * 71)), 251);
      entry_id = entry_id + 1;
    }
    var query_id: i32 = 0;
    while (query_id < 3072) {
      const address: i32 = @rem((((query_id * 9311) + (@divTrunc(query_id, 19) * 673)) + (zone * 397)), 65536);
      var depth: i32 = 0;
      var cursor: i32 = 1;
      var power: i32 = 32768;
      var selected: i32 = 0;
      var longest: i32 = 0;
      while ((cursor > 0 and depth < 16)) {
        const bit: i32 = @rem(@divTrunc(address, power), 2);
        if (bit == 0) {
          cursor = branch_zero[@intCast(cursor)];
        } else {
          cursor = branch_one[@intCast(cursor)];
        }
        depth = depth + 1;
        if (cursor > 0) {
          if (gateway[@intCast(cursor)] > 0) {
            selected = gateway[@intCast(cursor)];
            longest = depth;
          }
        }
        power = @divTrunc(power, 2);
      }
      digest = mix(digest, ((selected * 32) + longest));
      query_id = query_id + 1;
    }
    zone = zone + 1;
  }
  return digest;
}
