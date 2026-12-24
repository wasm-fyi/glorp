function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Interprets signed comparisons and nullable three-valued predicates over batched observation records.
const instructions = new Int32Array(new ArrayBuffer(4 * 9), 0, 9)
const stack_state = new Int32Array(new ArrayBuffer(4 * 9), 0, 9)

function __workloadChecksum() {
  let digest = 17
  let query_id = 0
  while (query_id < 42) {
    instructions[0] = 0
    instructions[1] = 1
    instructions[2] = 4 + query_id % 2
    instructions[3] = 2
    instructions[4] = 3
    instructions[5] = 5 - query_id % 2
    instructions[6] = 4 + quot(query_id, 2) % 2
    instructions[7] = 6
    instructions[8] = 6 + query_id % 2
    let row = 0
    let matches = 0
    let nulls = 0
    while (row < 4096) {
      let index = 0
      let depth = 0
      while (index < 9) {
        let opcode = instructions[index]
        if (opcode < 4) {
          let sample = (row * (53 + opcode * 11) + quot(row, 19) * 17 + query_id * 23) % 251
          let missing = (row * (31 + opcode * 4) + query_id * 13) % 37
          let limit = 61 + (query_id * 11 + opcode * 31) % 119
          let value = 2
          if (missing > 4) {
            value = 0
            if (sample > limit) {
              value = 1
            }
          }
          stack_state[depth] = value
          depth = depth + 1
        } else if (opcode < 6) {
          let left = stack_state[depth - 2]
          let right = stack_state[depth - 1]
          let value = 2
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
          let value = stack_state[depth - 1]
          if (value < 2) {
            stack_state[depth - 1] = 1 - value
          }
        } else {
          let value = stack_state[depth - 1]
          if (value == 2) {
            stack_state[depth - 1] = 0
          }
        }
        let observed = stack_state[0]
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
