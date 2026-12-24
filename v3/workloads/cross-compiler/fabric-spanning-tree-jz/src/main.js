function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
const head_weight = new Int32Array(new ArrayBuffer(4 * 257), 0, 257)
const next_edge = new Int32Array(new ArrayBuffer(4 * 3073), 0, 3073)
const from_node = new Int32Array(new ArrayBuffer(4 * 3073), 0, 3073)
const to_node = new Int32Array(new ArrayBuffer(4 * 3073), 0, 3073)
const leader = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const size_group = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)

function __workloadChecksum() {
  let digest = 17
  let district = 0
  while (district < 24) {
    let weight = 0
    while (weight < 257) {
      head_weight[weight] = 0
      weight = weight + 1
    }
    let node_id = 0
    while (node_id < 512) {
      leader[node_id] = node_id
      size_group[node_id] = 1
      node_id = node_id + 1
    }
    let edge = 1
    while (edge <= 3072) {
      let from_id = (edge * 31 + quot(edge, 19) * 71 + district * 43) % 512
      let to_id = (from_id + 1 + (edge * 173 + district * 13) % 511) % 512
      weight = 1 + (edge * 97 + quot(edge, 37) * 29 + district * 137) % 256
      if (edge <= 512) {
        from_id = edge - 1
        to_id = edge % 512
      }
      from_node[edge] = from_id
      to_node[edge] = to_id
      next_edge[edge] = head_weight[weight]
      head_weight[weight] = edge
      edge = edge + 1
    }
    let connected = 0
    let total = 0
    weight = 1
    while (weight < 257 && connected < 511) {
      edge = head_weight[weight]
      while (edge > 0 && connected < 511) {
        let a = from_node[edge]
        let b = to_node[edge]
        while (leader[a] != a) {
          let prior = leader[a]
          leader[a] = leader[prior]
          a = leader[a]
        }
        while (leader[b] != b) {
          let prior = leader[b]
          leader[b] = leader[prior]
          b = leader[b]
        }
        if (a != b) {
          if (size_group[a] < size_group[b]) {
            let swap = a
            a = b
            b = swap
          }
          leader[b] = a
          size_group[a] = size_group[a] + size_group[b]
          connected = connected + 1
          total = total + weight
        }
        edge = next_edge[edge]
      }
      weight = weight + 1
    }
    digest = mix(digest, total)
    digest = mix(digest, connected)
    district = district + 1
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
