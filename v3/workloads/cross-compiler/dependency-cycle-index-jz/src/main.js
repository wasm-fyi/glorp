function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
const inputs = new Int32Array(new ArrayBuffer(4 * 2048), 0, 2048)
const rev_start = new Int32Array(new ArrayBuffer(4 * 513), 0, 513)
const reverse_next = new Int32Array(new ArrayBuffer(4 * 513), 0, 513)
const reverse_edge = new Int32Array(new ArrayBuffer(4 * 2048), 0, 2048)
const visited = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const component_label = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const vertex_stack = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const edge_stack = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const finish_order = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)

function __workloadChecksum() {
  let digest = 17
  let repository = 0
  while (repository < 24) {
    let vertex = 0
    while (vertex <= 512) {
      rev_start[vertex] = 0
      vertex = vertex + 1
    }
    vertex = 0
    while (vertex < 512) {
      visited[vertex] = 0
      component_label[vertex] = 0
      let j = 0
      while (j < 4) {
        let target = quot(vertex, 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) % 32
        if (j == 3 && vertex < 480 && (vertex + repository) % 19 == 0) {
          target = target + 32
        }
        inputs[vertex * 4 + j] = target
        rev_start[target + 1] = rev_start[target + 1] + 1
        j = j + 1
      }
      vertex = vertex + 1
    }
    vertex = 0
    while (vertex < 512) {
      rev_start[vertex + 1] = rev_start[vertex + 1] + rev_start[vertex]
      reverse_next[vertex] = rev_start[vertex]
      vertex = vertex + 1
    }
    let edge = 0
    while (edge < 2048) {
      let target = inputs[edge]
      let slot = reverse_next[target]
      reverse_edge[slot] = quot(edge, 4)
      reverse_next[target] = slot + 1
      edge = edge + 1
    }
    let finished = 0
    let root = 0
    while (root < 512) {
      if (visited[root] == 0) {
        visited[root] = 1
        vertex_stack[0] = root
        edge_stack[0] = 0
        let depth = 1
        while (depth > 0) {
          vertex = vertex_stack[depth - 1]
          let probe = edge_stack[depth - 1]
          if (probe == 4) {
            finish_order[finished] = vertex
            finished = finished + 1
            depth = depth - 1
          } else {
            edge_stack[depth - 1] = probe + 1
            let target = inputs[vertex * 4 + probe]
            if (visited[target] == 0) {
              visited[target] = 1
              vertex_stack[depth] = target
              edge_stack[depth] = 0
              depth = depth + 1
            }
          }
        }
      }
      root = root + 1
    }
    let group = 1
    while (finished > 0) {
      finished = finished - 1
      root = finish_order[finished]
      if (component_label[root] == 0) {
        component_label[root] = group
        vertex_stack[0] = root
        let depth = 1
        let size = 0
        let smallest = root
        while (depth > 0) {
          depth = depth - 1
          vertex = vertex_stack[depth]
          size = size + 1
          if (vertex < smallest) {
            smallest = vertex
          }
          edge = rev_start[vertex]
          let limit = rev_start[vertex + 1]
          while (edge < limit) {
            let target = reverse_edge[edge]
            if (component_label[target] == 0) {
              component_label[target] = group
              vertex_stack[depth] = target
              depth = depth + 1
            }
            edge = edge + 1
          }
        }
        component_label[smallest] = 512 + size * 1024
        group = group + 1
      }
    }
    vertex = 0
    while (vertex < 512) {
      if (component_label[vertex] > 512) {
        let encoded = component_label[vertex]
        digest = mix(digest, vertex)
        digest = mix(digest, quot(encoded, 1024))
      }
      vertex = vertex + 1
    }
    repository = repository + 1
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
