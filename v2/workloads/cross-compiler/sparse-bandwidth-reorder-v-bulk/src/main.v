module main

__global (
    head_edge []int
    edge_next []int
    target_node []int
    degrees []int
    order_id []int
    queue []int
    candidates []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
@[export: 'benchmark']
fn benchmark() int {
    if head_edge.len == 0 {
        head_edge = []int{len: 384, init: 0}
    }
    if edge_next.len == 0 {
        edge_next = []int{len: 3072, init: 0}
    }
    if target_node.len == 0 {
        target_node = []int{len: 3072, init: 0}
    }
    if degrees.len == 0 {
        degrees = []int{len: 384, init: 0}
    }
    if order_id.len == 0 {
        order_id = []int{len: 384, init: 0}
    }
    if queue.len == 0 {
        queue = []int{len: 384, init: 0}
    }
    if candidates.len == 0 {
        candidates = []int{len: 384, init: 0}
    }
  mut digest := 17
  mut mesh_case := 0
  for mesh_case < 24 {
    mut vertex := 0
    for vertex < 384 {
      head_edge[vertex] = 0
      degrees[vertex] = 0
      order_id[vertex] = -1
      vertex = vertex + 1
    }
    mut edge := 0
    vertex = 0
    for vertex < 384 {
      mut side_no := 0
      for side_no < 3 {
        mut destination := (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) % 79) % 384
        if side_no == 0 {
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
    mut root := 0
    vertex = 1
    for vertex < 384 {
      if degrees[vertex] < degrees[root] {
        root = vertex
      }
      vertex = vertex + 1
    }
    mut read_index := 0
    mut write_index := 1
    order_id[root] = 0
    queue[0] = root
    for read_index < write_index {
      vertex = queue[read_index]
      edge = head_edge[vertex]
      mut candidate_count := 0
      for edge > 0 {
        mut neighbor := target_node[edge - 1]
        if order_id[neighbor] < 0 {
          order_id[neighbor] = 0
          mut position := candidate_count
          mut key := degrees[neighbor] * 384 + neighbor
          mut sorting := 1
          for position > 0 && sorting > 0 {
            mut previous_id := candidates[position - 1]
            if degrees[previous_id] * 384 + previous_id > key {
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
      mut i := 0
      for i < candidate_count {
        mut neighbor := candidates[i]
        order_id[neighbor] = write_index
        queue[write_index] = neighbor
        write_index = write_index + 1
        i = i + 1
      }
      read_index = read_index + 1
    }
    mut prior_width := 0
    mut reordered_width := 0
    mut distance_sum := 0
    vertex = 0
    for vertex < 384 {
      edge = head_edge[vertex]
      for edge > 0 {
        mut neighbor := target_node[edge - 1]
        mut old_delta := vertex - neighbor
        mut new_delta := order_id[vertex] - order_id[neighbor]
        if old_delta < 0 {
          old_delta = 0 - old_delta
        }
        if new_delta < 0 {
          new_delta = 0 - new_delta
        }
        if old_delta > prior_width {
          prior_width = old_delta
        }
        if new_delta > reordered_width {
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
