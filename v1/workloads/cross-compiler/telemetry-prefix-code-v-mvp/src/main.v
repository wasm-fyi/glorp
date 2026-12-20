module main

__global (
    weights []int
    parent_node []int
    left_child []int
    right_child []int
    active []int
    path_bits []int
    symbols []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
@[export: 'benchmark']
fn benchmark() int {
    if weights.len == 0 {
        weights = []int{len: 128, init: 0}
    }
    if parent_node.len == 0 {
        parent_node = []int{len: 128, init: 0}
    }
    if left_child.len == 0 {
        left_child = []int{len: 128, init: 0}
    }
    if right_child.len == 0 {
        right_child = []int{len: 128, init: 0}
    }
    if active.len == 0 {
        active = []int{len: 128, init: 0}
    }
    if path_bits.len == 0 {
        path_bits = []int{len: 64, init: 0}
    }
    if symbols.len == 0 {
        symbols = []int{len: 1024, init: 0}
    }
  mut digest := 17
  mut segment := 0
  for segment < 30 {
    mut i := 0
    for i < 128 {
      active[i] = 0
      weights[i] = 0
      parent_node[i] = 0
      i = i + 1
    }
    i = 0
    for i < 1024 {
      mut symbol := (i * 71 + segment * 17 + (i / 19) * 13) % 64
      if i % 7 < 4 {
        symbol = (i * 3 + segment * 11 + (i / 13) * 17) % 19
      }
      symbols[i] = symbol
      weights[symbol] = weights[symbol] + 1
      active[symbol] = 1
      i = i + 1
    }
    mut used := 64
    mut creating := 1
    mut root := 0
    for creating > 0 {
      mut first := 128
      mut second := 128
      mut first_cost := 2048
      mut second_cost := 2048
      i = 0
      for i < used {
        if active[i] == 1 {
          mut cost := weights[i]
          if cost < first_cost {
            second_cost = first_cost
            second = first
            first_cost = cost
            first = i
          } else if cost < second_cost {
            second_cost = cost
            second = i
          }
        }
        i = i + 1
      }
      if second == 128 {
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
    mut bit_count := 0
    i = 0
    for i < 1024 {
      mut symbol := symbols[i]
      mut depth := 0
      mut node_id := symbol
      for node_id != root {
        mut parent := parent_node[node_id]
        mut branch := 0
        if right_child[parent] == node_id {
          branch = 1
        }
        path_bits[depth] = branch
        depth = depth + 1
        node_id = parent
      }
      bit_count = bit_count + depth
      node_id = root
      for depth > 0 {
        depth = depth - 1
        if path_bits[depth] == 0 {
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
