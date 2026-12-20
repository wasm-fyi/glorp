var residual: [2304]i32 = @splat(0);
var queue: [48]i32 = @splat(0);
var parent_node: [48]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&residual, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var network: i32 = 0;
  while (network < 25) {
    resetWorkingSet();
    var i: i32 = 2304;
    var node_id: i32 = 1;
    while (node_id < 47) {
      if (node_id < 13) {
        residual[@intCast(node_id)] = 6 + @rem(((node_id * 19) + (network * 23)), 37);
      }
      if (node_id > 34) {
        residual[@intCast(((node_id * 48) + 47))] = 9 + @rem(((node_id * 43) + (network * 11)), 29);
      }
      var target: i32 = node_id + 1;
      while (target < 47) {
        if ((@rem((((node_id * 31) + (target * 19)) + (network * 11)), 83) < 11 or target == (node_id + 1))) {
          residual[@intCast(((node_id * 48) + target))] = 1 + @rem((((node_id * 13) + (target * 29)) + (network * 37)), 24);
        }
        target = target + 1;
      }
      node_id = node_id + 1;
    }
    var total: i32 = 0;
    var searching: i32 = 1;
    while (searching > 0) {
      i = 0;
      while (i < 48) {
        parent_node[@intCast(i)] = (-1);
        i = i + 1;
      }
      parent_node[@intCast(0)] = 0;
      queue[@intCast(0)] = 0;
      var read_index: i32 = 0;
      var write_index: i32 = 1;
      while ((read_index < write_index and parent_node[@intCast(47)] < 0)) {
        node_id = queue[@intCast(read_index)];
        var target: i32 = 0;
        while (target < 48) {
          if ((parent_node[@intCast(target)] < 0 and residual[@intCast(((node_id * 48) + target))] > 0)) {
            parent_node[@intCast(target)] = node_id;
            queue[@intCast(write_index)] = target;
            write_index = write_index + 1;
          }
          target = target + 1;
        }
        read_index = read_index + 1;
      }
      if (parent_node[@intCast(47)] < 0) {
        searching = 0;
      } else {
        var water: i32 = 1000;
        node_id = 47;
        while (node_id > 0) {
          const from_id: i32 = parent_node[@intCast(node_id)];
          const capacity: i32 = residual[@intCast(((from_id * 48) + node_id))];
          if (capacity < water) {
            water = capacity;
          }
          node_id = from_id;
        }
        node_id = 47;
        while (node_id > 0) {
          const from_id: i32 = parent_node[@intCast(node_id)];
          const forward_index: i32 = (from_id * 48) + node_id;
          const reverse_index: i32 = (node_id * 48) + from_id;
          residual[@intCast(forward_index)] = residual[@intCast(forward_index)] - water;
          residual[@intCast(reverse_index)] = residual[@intCast(reverse_index)] + water;
          node_id = from_id;
        }
        total = total + water;
      }
    }
    digest = mix(digest, total);
    network = network + 1;
  }
  return digest;
}
