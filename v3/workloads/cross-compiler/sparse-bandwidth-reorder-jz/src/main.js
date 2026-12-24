function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
const head_edge = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const edge_next = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const target_node = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const degrees = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const order_id = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const queue = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const candidates = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)

function __workloadChecksum() {
  let digest = 17
  let mesh_case = 0
  while (mesh_case < 24) {
    let vertex = 0
    while (vertex < 384) {
      head_edge[vertex] = 0
      degrees[vertex] = 0
      order_id[vertex] = -1
      vertex = vertex + 1
    }
    let edge = 0
    vertex = 0
    while (vertex < 384) {
      let side_no = 0
      while (side_no < 3) {
        let destination = (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) % 79) % 384
        if (side_no == 0) {
          destination = (vertex + 1) % 384
        }
        target_node[edge] = destination
        edge_next[edge] = head_edge[vertex]
        head_edge[vertex] = edge + 1
        target_node[edge + 1] = vertex
        edge_next[edge + 1] = head_edge[destination]
        head_edge[destination] = edge + 2
        degrees[vertex] = degrees[vertex] + 1
        degrees[destination] = degrees[destination] + 1
        edge = edge + 2
        side_no = side_no + 1
      }
      vertex = vertex + 1
    }
    let root = 0
    vertex = 1
    while (vertex < 384) {
      if (degrees[vertex] < degrees[root]) {
        root = vertex
      }
      vertex = vertex + 1
    }
    let read_index = 0
    let write_index = 1
    order_id[root] = 0
    queue[0] = root
    while (read_index < write_index) {
      vertex = queue[read_index]
      edge = head_edge[vertex]
      let candidate_count = 0
      while (edge > 0) {
        let neighbor = target_node[edge - 1]
        if (order_id[neighbor] < 0) {
          order_id[neighbor] = 0
          let position = candidate_count
          let key = degrees[neighbor] * 384 + neighbor
          let sorting = 1
          while (position > 0 && sorting > 0) {
            let previous_id = candidates[position - 1]
            if (degrees[previous_id] * 384 + previous_id > key) {
              candidates[position] = previous_id
              position = position - 1
            } else {
              sorting = 0
            }
          }
          candidates[position] = neighbor
          candidate_count = candidate_count + 1
        }
        edge = edge_next[edge - 1]
      }
      let i = 0
      while (i < candidate_count) {
        let neighbor = candidates[i]
        order_id[neighbor] = write_index
        queue[write_index] = neighbor
        write_index = write_index + 1
        i = i + 1
      }
      read_index = read_index + 1
    }
    let prior_width = 0
    let reordered_width = 0
    let distance_sum = 0
    vertex = 0
    while (vertex < 384) {
      edge = head_edge[vertex]
      while (edge > 0) {
        let neighbor = target_node[edge - 1]
        let old_delta = vertex - neighbor
        let new_delta = order_id[vertex] - order_id[neighbor]
        if (old_delta < 0) {
          old_delta = 0 - old_delta
        }
        if (new_delta < 0) {
          new_delta = 0 - new_delta
        }
        if (old_delta > prior_width) {
          prior_width = old_delta
        }
        if (new_delta > reordered_width) {
          reordered_width = new_delta
        }
        distance_sum = distance_sum + new_delta
        edge = edge_next[edge - 1]
      }
      vertex = vertex + 1
    }
    digest = mix(digest, prior_width)
    digest = mix(digest, reordered_width)
    digest = mix(digest, distance_sum)
    mesh_case = mesh_case + 1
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
