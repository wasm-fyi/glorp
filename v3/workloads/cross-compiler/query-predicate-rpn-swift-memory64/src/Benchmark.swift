private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Interprets signed comparisons and nullable three-valued predicates over batched observation records.
private var instructions = InlineArray<9, Int32>(repeating: 0)
private var stack_state = InlineArray<9, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var query_id: Int32 = 0
  while (query_id < 42) {
    instructions[Int(0)] = 0
    instructions[Int(1)] = 1
    instructions[Int(2)] = 4 + query_id % 2
    instructions[Int(3)] = 2
    instructions[Int(4)] = 3
    instructions[Int(5)] = 5 - query_id % 2
    instructions[Int(6)] = 4 + (query_id / 2) % 2
    instructions[Int(7)] = 6
    instructions[Int(8)] = 6 + query_id % 2
    var row: Int32 = 0
    var matches: Int32 = 0
    var nulls: Int32 = 0
    while (row < 4096) {
      var index: Int32 = 0
      var depth: Int32 = 0
      while (index < 9) {
        var opcode: Int32 = instructions[Int(index)]
        if (opcode < 4) {
          var sample: Int32 = (row * (53 + opcode * 11) + (row / 19) * 17 + query_id * 23) % 251
          var missing: Int32 = (row * (31 + opcode * 4) + query_id * 13) % 37
          var limit: Int32 = 61 + (query_id * 11 + opcode * 31) % 119
          var value: Int32 = 2
          if (missing > 4) {
            value = 0
            if (sample > limit) {
              value = 1
            }
          }
          stack_state[Int(depth)] = value
          depth = depth + 1
        } else if (opcode < 6) {
          var left: Int32 = stack_state[Int(depth - 2)]
          var right: Int32 = stack_state[Int(depth - 1)]
          var value: Int32 = 2
          if (opcode == 4) {
            if (left == 0 || right == 0) {
              value = 0
            } else if (left == 1 && right == 1) {
              value = 1
            }
          } else {
            if (left == 1 || right == 1) {
              value = 1
            } else if (left == 0 && right == 0) {
              value = 0
            }
          }
          depth = depth - 1
          stack_state[Int(depth - 1)] = value
        } else if (opcode == 6) {
          var value: Int32 = stack_state[Int(depth - 1)]
          if (value < 2) {
            stack_state[Int(depth - 1)] = 1 - value
          }
        } else {
          var value: Int32 = stack_state[Int(depth - 1)]
          if (value == 2) {
            stack_state[Int(depth - 1)] = 0
          }
        }
        var observed: Int32 = stack_state[Int(0)]
        if (index == 8) {
          if (observed == 1) {
            matches = matches + 1
            digest = mix(digest, row)
          } else if (observed == 2) {
            nulls = nulls + 1
          }
        }
        index = index + 1
      }
      row = row + 1
    }
    digest = mix(digest, matches)
    digest = mix(digest, nulls)
    query_id = query_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
