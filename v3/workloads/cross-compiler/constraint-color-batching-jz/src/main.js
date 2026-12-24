function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
const incident = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const incidence_next = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const incidence_item = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const forbidden = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const batch_color = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)

function __workloadChecksum() {
  let digest = 17
  let scene = 0
  while (scene < 32) {
    let node_id = 0
    while (node_id < 1536) {
      incident[node_id] = 0
      node_id = node_id + 1
    }
    let color = 0
    while (color < 128) {
      forbidden[color] = 0
      color = color + 1
    }
    let edge = 0
    while (edge < 1536) {
      let first = (edge * 71 + quot(edge, 11) * 47 + scene * 29) % 1536
      let second = (first + 1 + (edge * 31 + scene * 17) % 53) % 1536
      let side_id = 0
      while (side_id < 2) {
        node_id = first
        if (side_id == 1) {
          node_id = second
        }
        let item = incident[node_id]
        while (item > 0) {
          let prev = incidence_item[item - 1]
          color = batch_color[prev]
          forbidden[color] = edge + 1
          item = incidence_next[item - 1]
        }
        side_id = side_id + 1
      }
      color = 0
      while (forbidden[color] == edge + 1) {
        color = color + 1
      }
      batch_color[edge] = color
      let base = 2 * edge
      incidence_item[base] = edge
      incidence_item[base + 1] = edge
      incidence_next[base] = incident[first]
      incidence_next[base + 1] = incident[second]
      incident[first] = base + 1
      incident[second] = base + 2
      digest = mix(digest, color)
      edge = edge + 1
    }
    scene = scene + 1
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
