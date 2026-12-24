function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
const branch_zero = new Int32Array(new ArrayBuffer(4 * 8192), 0, 8192)
const branch_one = new Int32Array(new ArrayBuffer(4 * 8192), 0, 8192)
const gateway = new Int32Array(new ArrayBuffer(4 * 8192), 0, 8192)

function __workloadChecksum() {
  let digest = 17
  let zone = 0
  while (zone < 32) {
    let index = 0
    while (index < 8192) {
      branch_zero[index] = 0
      branch_one[index] = 0
      gateway[index] = 0
      index = index + 1
    }
    let next_node = 2
    let entry_id = 0
    while (entry_id < 432) {
      let address = (entry_id * 9337 + quot(entry_id, 17) * 9871 + zone * 9677) % 65536
      let length = 3 + (entry_id * 37 + quot(entry_id, 23) * 19 + zone * 13) % 14
      let cursor = 1
      let power = 32768
      let depth = 0
      while (depth < length) {
        let bit = quot(address, power) % 2
        let child = branch_zero[cursor]
        if (bit == 1) {
          child = branch_one[cursor]
        }
        if (child == 0) {
          child = next_node
          next_node = next_node + 1
          if (bit == 0) {
            branch_zero[cursor] = child
          } else {
            branch_one[cursor] = child
          }
        }
        cursor = child
        power = quot(power, 2)
        depth = depth + 1
      }
      gateway[cursor] = 1 + (entry_id * 113 + zone * 71) % 251
      entry_id = entry_id + 1
    }
    let query_id = 0
    while (query_id < 3072) {
      let address = (query_id * 9311 + quot(query_id, 19) * 673 + zone * 397) % 65536
      let depth = 0
      let cursor = 1
      let power = 32768
      let selected = 0
      let longest = 0
      while (cursor > 0 && depth < 16) {
        let bit = quot(address, power) % 2
        if (bit == 0) {
          cursor = branch_zero[cursor]
        } else {
          cursor = branch_one[cursor]
        }
        depth = depth + 1
        if (cursor > 0) {
          if (gateway[cursor] > 0) {
            selected = gateway[cursor]
            longest = depth
          }
        }
        power = quot(power, 2)
      }
      digest = mix(digest, selected * 32 + longest)
      query_id = query_id + 1
    }
    zone = zone + 1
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
