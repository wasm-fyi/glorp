function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
const weights = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const parent_node = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const left_child = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const right_child = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const active = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const path_bits = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const symbols = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)

function __workloadChecksum() {
  let digest = 17
  let segment = 0
  while (segment < 30) {
    let i = 0
    while (i < 128) {
      active[i] = 0
      weights[i] = 0
      parent_node[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 1024) {
      let symbol = (i * 71 + segment * 17 + quot(i, 19) * 13) % 64
      if (i % 7 < 4) {
        symbol = (i * 3 + segment * 11 + quot(i, 13) * 17) % 19
      }
      symbols[i] = symbol
      weights[symbol] = weights[symbol] + 1
      active[symbol] = 1
      i = i + 1
    }
    let used = 64
    let creating = 1
    let root = 0
    while (creating > 0) {
      let first = 128
      let second = 128
      let first_cost = 2048
      let second_cost = 2048
      i = 0
      while (i < used) {
        if (active[i] == 1) {
          let cost = weights[i]
          if (cost < first_cost) {
            second_cost = first_cost
            second = first
            first_cost = cost
            first = i
          } else if (cost < second_cost) {
            second_cost = cost
            second = i
          }
        }
        i = i + 1
      }
      if (second == 128) {
        creating = 0
        root = first
      } else {
        weights[used] = first_cost + second_cost
        parent_node[first] = used
        parent_node[second] = used
        left_child[used] = first
        right_child[used] = second
        active[first] = 0
        active[second] = 0
        active[used] = 1
        used = used + 1
      }
    }
    let bit_count = 0
    i = 0
    while (i < 1024) {
      let symbol = symbols[i]
      let depth = 0
      let node_id = symbol
      while (node_id != root) {
        let parent = parent_node[node_id]
        let branch = 0
        if (right_child[parent] == node_id) {
          branch = 1
        }
        path_bits[depth] = branch
        depth = depth + 1
        node_id = parent
      }
      bit_count = bit_count + depth
      node_id = root
      while (depth > 0) {
        depth = depth - 1
        if (path_bits[depth] == 0) {
          node_id = left_child[node_id]
        } else {
          node_id = right_child[node_id]
        }
      }
      digest = mix(digest, node_id)
      i = i + 1
    }
    digest = mix(digest, bit_count)
    segment = segment + 1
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
