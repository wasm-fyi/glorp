function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
const children = new Int32Array(new ArrayBuffer(4 * 131072), 0, 131072)
const counts = new Int32Array(new ArrayBuffer(4 * 8192), 0, 8192)
const letters = new Int32Array(new ArrayBuffer(4 * 15), 0, 15)

function __workloadChecksum() {
  let digest = 17
  let depot = 0
  while (depot < 12) {
    let pos = 0
    while (pos < 131072) {
      children[pos] = 0
      pos = pos + 1
    }
    let item = 0
    let next_node = 1
    while (item < 512) {
      let length = 5 + (item * 17 + depot) % 8
      pos = 0
      while (pos < length) {
        let symbol = (quot(item, 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16
        if (pos < 3) {
          symbol = (quot(item, 19) * (pos + 7) + depot * 3) % 16
        }
        letters[pos] = symbol
        pos = pos + 1
      }
      let node_id = 0
      pos = 0
      while (pos < length) {
        let edge = node_id * 16 + letters[pos]
        let child = children[edge]
        if (child == 0) {
          child = next_node
          next_node = next_node + 1
          children[edge] = child
          counts[child] = 0
        }
        counts[child] = counts[child] + 1
        node_id = child
        pos = pos + 1
      }
      node_id = 0
      pos = 0
      while (pos < length - 2) {
        node_id = children[node_id * 16 + letters[pos]]
        digest = mix(digest, counts[node_id])
        pos = pos + 1
      }
      item = item + 1
    }
    digest = mix(digest, next_node)
    depot = depot + 1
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
