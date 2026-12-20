var run_key: [4096]i32 = @splat(0);
var run_amount: [4096]i32 = @splat(0);
var cursors: [16]i32 = @splat(0);
var winners: [32]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var day: i32 = 0;
  while (day < 24) {
    var run_id: i32 = 0;
    while (run_id < 16) {
      var timestamp: i32 = @rem(((run_id * 19) + (day * 13)), 59);
      var index: i32 = 0;
      while (index < 256) {
        timestamp = timestamp + @rem(((((run_id * 37) + (index * 97)) + (day * 71)) + (@divTrunc(index, 19) * 13)), 9);
        const offset: i32 = (run_id * 256) + index;
        run_key[@intCast(offset)] = timestamp;
        run_amount[@intCast(offset)] = @rem((((run_id * 19) + (index * 23)) + (day * 17)), 101) + 1;
        index = index + 1;
      }
      cursors[@intCast(run_id)] = 0;
      winners[@intCast((16 + run_id))] = run_id;
      run_id = run_id + 1;
    }
    var node_id: i32 = 15;
    while (node_id > 0) {
      const left: i32 = winners[@intCast((2 * node_id))];
      const right: i32 = winners[@intCast(((2 * node_id) + 1))];
      var candidate: i32 = right;
      if (run_key[@intCast((256 * left))] <= run_key[@intCast((256 * right))]) {
        candidate = left;
      }
      winners[@intCast(node_id)] = candidate;
      node_id = node_id - 1;
    }
    var last_key: i32 = 16384;
    var quantity: i32 = 0;
    var input_count: i32 = 0;
    while (input_count < 4096) {
      run_id = winners[@intCast(1)];
      const cursor: i32 = cursors[@intCast(run_id)];
      const offset: i32 = (run_id * 256) + cursor;
      const key: i32 = run_key[@intCast(offset)];
      if (key != last_key) {
        if (quantity > 0) {
          digest = mix(digest, last_key);
          digest = mix(digest, quantity);
        }
        last_key = key;
        quantity = 0;
      }
      quantity = quantity + run_amount[@intCast(offset)];
      digest = mix(digest, run_id);
      cursors[@intCast(run_id)] = cursor + 1;
      node_id = @divTrunc((16 + run_id), 2);
      while (node_id > 0) {
        const left: i32 = winners[@intCast((2 * node_id))];
        const right: i32 = winners[@intCast(((2 * node_id) + 1))];
        var left_key: i32 = 16384;
        var right_key: i32 = 16384;
        var front: i32 = cursors[@intCast(left)];
        if (front < 256) {
          left_key = run_key[@intCast(((256 * left) + front))];
        }
        front = cursors[@intCast(right)];
        if (front < 256) {
          right_key = run_key[@intCast(((256 * right) + front))];
        }
        var candidate: i32 = right;
        if (left_key <= right_key) {
          candidate = left;
        }
        winners[@intCast(node_id)] = candidate;
        node_id = @divTrunc(node_id, 2);
      }
      input_count = input_count + 1;
    }
    digest = mix(digest, last_key);
    digest = mix(digest, quantity);
    day = day + 1;
  }
  return digest;
}
