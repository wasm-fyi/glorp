module main

__global (
    residual []int
    queue []int
    parent_node []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
@[export: 'benchmark']
fn benchmark() int {
    if residual.len == 0 {
        residual = []int{len: 2304, init: 0}
    }
    if queue.len == 0 {
        queue = []int{len: 48, init: 0}
    }
    if parent_node.len == 0 {
        parent_node = []int{len: 48, init: 0}
    }
  mut digest := 17
  mut network := 0
  for network < 25 {
    mut i := 0
    for i < 2304 {
      residual[i] = 0
      i = i + 1
    }
    mut node_id := 1
    for node_id < 47 {
      if node_id < 13 {
        residual[node_id] = 6 + (node_id * 19 + network * 23) % 37
      }
      if node_id > 34 {
        residual[node_id * 48 + 47] = 9 + (node_id * 43 + network * 11) % 29
      }
      mut target := node_id + 1
      for target < 47 {
        if (node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1 {
          residual[node_id * 48 + target] = 1 + (node_id * 13 + target * 29 + network * 37) % 24
        }
        target = target + 1
      }
      node_id = node_id + 1
    }
    mut total := 0
    mut searching := 1
    for searching > 0 {
      i = 0
      for i < 48 {
        parent_node[i] = -1
        i = i + 1
      }
      parent_node[0] = 0
      queue[0] = 0
      mut read_index := 0
      mut write_index := 1
      for read_index < write_index && parent_node[47] < 0 {
        node_id = queue[read_index]
        mut target := 0
        for target < 48 {
          if parent_node[target] < 0 && residual[node_id * 48 + target] > 0 {
            parent_node[target] = node_id
            queue[write_index] = target
            write_index = write_index + 1
          }
          target = target + 1
        }
        read_index = read_index + 1
      }
      if parent_node[47] < 0 {
        searching = 0
      } else {
        mut water := 1000
        node_id = 47
        for node_id > 0 {
          mut from_id := parent_node[node_id]
          mut capacity := residual[from_id * 48 + node_id]
          if capacity < water {
            water = capacity
          }
          node_id = from_id
        }
        node_id = 47
        for node_id > 0 {
          mut from_id := parent_node[node_id]
          mut forward_index := from_id * 48 + node_id
          mut reverse_index := node_id * 48 + from_id
          residual[forward_index] = residual[forward_index] - water
          residual[reverse_index] = residual[reverse_index] + water
          node_id = from_id
        }
        total = total + water
      }
    }
    digest = mix(digest, total)
    network = network + 1
  }
  return digest
}
