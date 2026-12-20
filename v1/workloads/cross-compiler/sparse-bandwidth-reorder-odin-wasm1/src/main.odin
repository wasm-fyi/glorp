package main

head_edge: [384]i32
edge_next: [3072]i32
target_node: [3072]i32
degrees: [384]i32
order_id: [384]i32
queue: [384]i32
candidates: [384]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  mesh_case: i32 = 0
  for (mesh_case < 24) {
    vertex: i32 = 0
    for (vertex < 384) {
      head_edge[vertex] = 0
      degrees[vertex] = 0
      order_id[vertex] = -1
      vertex = vertex + 1
    }
    edge: i32 = 0
    vertex = 0
    for (vertex < 384) {
      side_no: i32 = 0
      for (side_no < 3) {
        destination: i32 = (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) % 79) % 384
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
    root: i32 = 0
    vertex = 1
    for (vertex < 384) {
      if (degrees[vertex] < degrees[root]) {
        root = vertex
      }
      vertex = vertex + 1
    }
    read_index: i32 = 0
    write_index: i32 = 1
    order_id[root] = 0
    queue[0] = root
    for (read_index < write_index) {
      vertex = queue[read_index]
      edge = head_edge[vertex]
      candidate_count: i32 = 0
      for (edge > 0) {
        neighbor: i32 = target_node[edge - 1]
        if (order_id[neighbor] < 0) {
          order_id[neighbor] = 0
          position: i32 = candidate_count
          key: i32 = degrees[neighbor] * 384 + neighbor
          sorting: i32 = 1
          for (position > 0 && sorting > 0) {
            previous_id: i32 = candidates[position - 1]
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
      i: i32 = 0
      for (i < candidate_count) {
        neighbor: i32 = candidates[i]
        order_id[neighbor] = write_index
        queue[write_index] = neighbor
        write_index = write_index + 1
        i = i + 1
      }
      read_index = read_index + 1
    }
    prior_width: i32 = 0
    reordered_width: i32 = 0
    distance_sum: i32 = 0
    vertex = 0
    for (vertex < 384) {
      edge = head_edge[vertex]
      for (edge > 0) {
        neighbor: i32 = target_node[edge - 1]
        old_delta: i32 = vertex - neighbor
        new_delta: i32 = order_id[vertex] - order_id[neighbor]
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
