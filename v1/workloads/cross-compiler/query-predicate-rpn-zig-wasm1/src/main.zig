var instructions: [9]i32 = @splat(0);
var stack_state: [9]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Interprets signed comparisons and nullable three-valued predicates over batched observation records.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var query_id: i32 = 0;
  while (query_id < 42) {
    instructions[@intCast(0)] = 0;
    instructions[@intCast(1)] = 1;
    instructions[@intCast(2)] = 4 + @rem(query_id, 2);
    instructions[@intCast(3)] = 2;
    instructions[@intCast(4)] = 3;
    instructions[@intCast(5)] = 5 - @rem(query_id, 2);
    instructions[@intCast(6)] = 4 + @rem(@divTrunc(query_id, 2), 2);
    instructions[@intCast(7)] = 6;
    instructions[@intCast(8)] = 6 + @rem(query_id, 2);
    var row: i32 = 0;
    var matches: i32 = 0;
    var nulls: i32 = 0;
    while (row < 4096) {
      var index: i32 = 0;
      var depth: i32 = 0;
      while (index < 9) {
        const opcode: i32 = instructions[@intCast(index)];
        if (opcode < 4) {
          const sample: i32 = @rem((((row * (53 + (opcode * 11))) + (@divTrunc(row, 19) * 17)) + (query_id * 23)), 251);
          const missing: i32 = @rem(((row * (31 + (opcode * 4))) + (query_id * 13)), 37);
          const limit: i32 = 61 + @rem(((query_id * 11) + (opcode * 31)), 119);
          var value: i32 = 2;
          if (missing > 4) {
            value = 0;
            if (sample > limit) {
              value = 1;
            }
          }
          stack_state[@intCast(depth)] = value;
          depth = depth + 1;
        } else if (opcode < 6) {
          const left: i32 = stack_state[@intCast((depth - 2))];
          const right: i32 = stack_state[@intCast((depth - 1))];
          var value: i32 = 2;
          if (opcode == 4) {
            if ((left == 0 or right == 0)) {
              value = 0;
            } else if ((left == 1 and right == 1)) {
              value = 1;
            }
          } else {
            if ((left == 1 or right == 1)) {
              value = 1;
            } else if ((left == 0 and right == 0)) {
              value = 0;
            }
          }
          depth = depth - 1;
          stack_state[@intCast((depth - 1))] = value;
        } else if (opcode == 6) {
          const value: i32 = stack_state[@intCast((depth - 1))];
          if (value < 2) {
            stack_state[@intCast((depth - 1))] = 1 - value;
          }
        } else {
          const value: i32 = stack_state[@intCast((depth - 1))];
          if (value == 2) {
            stack_state[@intCast((depth - 1))] = 0;
          }
        }
        const observed: i32 = stack_state[@intCast(0)];
        if (index == 8) {
          if (observed == 1) {
            matches = matches + 1;
            digest = mix(digest, row);
          } else if (observed == 2) {
            nulls = nulls + 1;
          }
        }
        index = index + 1;
      }
      row = row + 1;
    }
    digest = mix(digest, matches);
    digest = mix(digest, nulls);
    query_id = query_id + 1;
  }
  return digest;
}
