var node_a: [768]i32 = @splat(0);
var node_b: [768]i32 = @splat(0);
var gate_kind: [768]i32 = @splat(0);
var levels: [768]i32 = @splat(0);
var previous: [768]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var board: i32 = 0;
  while (board < 24) {
    var node_id: i32 = 0;
    while (node_id < 768) {
      previous[@intCast(node_id)] = 2;
      if (node_id >= 32) {
        node_a[@intCast(node_id)] = @rem((((node_id * 17) + (@divTrunc(node_id, 31) * 73)) + (board * 19)), node_id);
        node_b[@intCast(node_id)] = @rem((((node_id * 71) + (@divTrunc(node_id, 17) * 31)) + (board * 43)), node_id);
        gate_kind[@intCast(node_id)] = @rem(((node_id * 17) + (board * 13)), 5);
      }
      node_id = node_id + 1;
    }
    var pattern: i32 = 0;
    while (pattern < 96) {
      node_id = 0;
      while (node_id < 32) {
        const seed: i32 = @rem((((node_id * 13) + (pattern * (31 + @rem(node_id, 7)))) + (board * 19)), 43);
        levels[@intCast(node_id)] = @rem(seed, 2);
        if (seed < 7) {
          levels[@intCast(node_id)] = 2;
        }
        node_id = node_id + 1;
      }
      while (node_id < 768) {
        const i: i32 = node_a[@intCast(node_id)];
        const j: i32 = node_b[@intCast(node_id)];
        const a: i32 = levels[@intCast(i)];
        const b: i32 = levels[@intCast(j)];
        const op: i32 = gate_kind[@intCast(node_id)];
        var value: i32 = 2;
        if (op == 0) {
          if ((a == 0 or b == 0)) {
            value = 0;
          } else if ((a == 1 and b == 1)) {
            value = 1;
          }
        } else if (op == 1) {
          if ((a == 1 or b == 1)) {
            value = 1;
          } else if ((a == 0 and b == 0)) {
            value = 0;
          }
        } else if (op == 2) {
          if ((a < 2 and b < 2)) {
            value = @rem((a + b), 2);
          }
        } else if (op == 3) {
          if (a < 2) {
            value = 1 - a;
          }
        } else {
          if (a == b) {
            value = a;
          }
        }
        levels[@intCast(node_id)] = value;
        if ((node_id >= 704 and value != previous[@intCast(node_id)])) {
          digest = mix(digest, ((node_id * 3) + value));
        }
        previous[@intCast(node_id)] = value;
        node_id = node_id + 1;
      }
      digest = mix(digest, pattern);
      pattern = pattern + 1;
    }
    board = board + 1;
  }
  return digest;
}
