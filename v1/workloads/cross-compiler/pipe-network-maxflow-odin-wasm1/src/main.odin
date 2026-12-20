package main

residual: [2304]i32
queue: [48]i32
parent_node: [48]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  network: i32 = 0
  for (network < 25) {
    i: i32 = 0
    for (i < 2304) {
      residual[i] = 0
      i = i + 1
    }
    node_id: i32 = 1
    for (node_id < 47) {
      if (node_id < 13) {
        residual[node_id] = 6 + (node_id * 19 + network * 23) % 37
      }
      if (node_id > 34) {
        residual[node_id * 48 + 47] = 9 + (node_id * 43 + network * 11) % 29
      }
      target: i32 = node_id + 1
      for (target < 47) {
        if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1) {
          residual[node_id * 48 + target] = 1 + (node_id * 13 + target * 29 + network * 37) % 24
        }
        target = target + 1
      }
      node_id = node_id + 1
    }
    total: i32 = 0
    searching: i32 = 1
    for (searching > 0) {
      i = 0
      for (i < 48) {
        parent_node[i] = -1
        i = i + 1
      }
      parent_node[0] = 0
      queue[0] = 0
      read_index: i32 = 0
      write_index: i32 = 1
      for (read_index < write_index && parent_node[47] < 0) {
        node_id = queue[read_index]
        target: i32 = 0
        for (target < 48) {
          if (parent_node[target] < 0 && residual[node_id * 48 + target] > 0) {
            parent_node[target] = node_id
            queue[write_index] = target
            write_index = write_index + 1
          }
          target = target + 1
        }
        read_index = read_index + 1
      }
      if (parent_node[47] < 0) {
        searching = 0
      } else {
        water: i32 = 1000
        node_id = 47
        for (node_id > 0) {
          from_id: i32 = parent_node[node_id]
          capacity: i32 = residual[from_id * 48 + node_id]
          if (capacity < water) {
            water = capacity
          }
          node_id = from_id
        }
        node_id = 47
        for (node_id > 0) {
          from_id: i32 = parent_node[node_id]
          forward_index: i32 = from_id * 48 + node_id
          reverse_index: i32 = node_id * 48 + from_id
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
