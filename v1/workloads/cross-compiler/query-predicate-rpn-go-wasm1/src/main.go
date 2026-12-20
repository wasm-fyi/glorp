package main

var instructions [9]int32
var stack_state [9]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Interprets signed comparisons and nullable three-valued predicates over batched observation records.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var query_id int32 = 0
  for (query_id < 42) {
    instructions[0] = 0
    instructions[1] = 1
    instructions[2] = 4 + query_id % 2
    instructions[3] = 2
    instructions[4] = 3
    instructions[5] = 5 - query_id % 2
    instructions[6] = 4 + (query_id / 2) % 2
    instructions[7] = 6
    instructions[8] = 6 + query_id % 2
    var row int32 = 0
    var matches int32 = 0
    var nulls int32 = 0
    for (row < 4096) {
      var index int32 = 0
      var depth int32 = 0
      for (index < 9) {
        var opcode int32 = instructions[index]
        if (opcode < 4) {
          var sample int32 = (row * (53 + opcode * 11) + (row / 19) * 17 + query_id * 23) % 251
          var missing int32 = (row * (31 + opcode * 4) + query_id * 13) % 37
          var limit int32 = 61 + (query_id * 11 + opcode * 31) % 119
          var value int32 = 2
          if (missing > 4) {
            value = 0
            if (sample > limit) {
              value = 1
            }
          }
          stack_state[depth] = value
          depth = depth + 1
        } else if (opcode < 6) {
          var left int32 = stack_state[depth - 2]
          var right int32 = stack_state[depth - 1]
          var value int32 = 2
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
          stack_state[depth - 1] = value
        } else if (opcode == 6) {
          var value int32 = stack_state[depth - 1]
          if (value < 2) {
            stack_state[depth - 1] = 1 - value
          }
        } else {
          var value int32 = stack_state[depth - 1]
          if (value == 2) {
            stack_state[depth - 1] = 0
          }
        }
        var observed int32 = stack_state[0]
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

func main() {}
