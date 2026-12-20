module main

__global (
    instructions []int
    stack_state []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Interprets signed comparisons and nullable three-valued predicates over batched observation records.
@[export: 'benchmark']
fn benchmark() int {
    if instructions.len == 0 {
        instructions = []int{len: 9, init: 0}
    }
    if stack_state.len == 0 {
        stack_state = []int{len: 9, init: 0}
    }
  mut digest := 17
  mut query_id := 0
  for query_id < 42 {
    instructions[0] = 0
    instructions[1] = 1
    instructions[2] = 4 + query_id % 2
    instructions[3] = 2
    instructions[4] = 3
    instructions[5] = 5 - query_id % 2
    instructions[6] = 4 + (query_id / 2) % 2
    instructions[7] = 6
    instructions[8] = 6 + query_id % 2
    mut row := 0
    mut matches := 0
    mut nulls := 0
    for row < 4096 {
      mut index := 0
      mut depth := 0
      for index < 9 {
        mut opcode := instructions[index]
        if opcode < 4 {
          mut sample := (row * (53 + opcode * 11) + (row / 19) * 17 + query_id * 23) % 251
          mut missing := (row * (31 + opcode * 4) + query_id * 13) % 37
          mut limit := 61 + (query_id * 11 + opcode * 31) % 119
          mut value := 2
          if missing > 4 {
            value = 0
            if sample > limit {
              value = 1
            }
          }
          stack_state[depth] = value
          depth = depth + 1
        } else if opcode < 6 {
          mut left := stack_state[depth - 2]
          mut right := stack_state[depth - 1]
          mut value := 2
          if opcode == 4 {
            if left == 0 || right == 0 {
              value = 0
            } else if left == 1 && right == 1 {
              value = 1
            }
          } else {
            if left == 1 || right == 1 {
              value = 1
            } else if left == 0 && right == 0 {
              value = 0
            }
          }
          depth = depth - 1
          stack_state[depth - 1] = value
        } else if opcode == 6 {
          mut value := stack_state[depth - 1]
          if value < 2 {
            stack_state[depth - 1] = 1 - value
          }
        } else {
          mut value := stack_state[depth - 1]
          if value == 2 {
            stack_state[depth - 1] = 0
          }
        }
        mut observed := stack_state[0]
        if index == 8 {
          if observed == 1 {
            matches = matches + 1
            digest = mix(digest, row)
          } else if observed == 2 {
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
