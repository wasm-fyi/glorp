module main

__global (
    head_weight []int
    next_edge []int
    from_node []int
    to_node []int
    leader []int
    size_group []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
@[export: 'benchmark']
fn benchmark() int {
    if head_weight.len == 0 {
        head_weight = []int{len: 257, init: 0}
    }
    if next_edge.len == 0 {
        next_edge = []int{len: 3073, init: 0}
    }
    if from_node.len == 0 {
        from_node = []int{len: 3073, init: 0}
    }
    if to_node.len == 0 {
        to_node = []int{len: 3073, init: 0}
    }
    if leader.len == 0 {
        leader = []int{len: 512, init: 0}
    }
    if size_group.len == 0 {
        size_group = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut district := 0
  for district < 24 {
    mut weight := 0
    for weight < 257 {
      head_weight[weight] = 0
      weight = weight + 1
    }
    mut node_id := 0
    for node_id < 512 {
      leader[node_id] = node_id
      size_group[node_id] = 1
      node_id = node_id + 1
    }
    mut edge := 1
    for edge <= 3072 {
      mut from_id := (edge * 31 + (edge / 19) * 71 + district * 43) % 512
      mut to_id := (from_id + 1 + (edge * 173 + district * 13) % 511) % 512
      weight = 1 + (edge * 97 + (edge / 37) * 29 + district * 137) % 256
      if edge <= 512 {
        from_id = edge - 1
        to_id = edge % 512
      }
      from_node[edge] = from_id
      to_node[edge] = to_id
      next_edge[edge] = head_weight[weight]
      head_weight[weight] = edge
      edge = edge + 1
    }
    mut connected := 0
    mut total := 0
    weight = 1
    for weight < 257 && connected < 511 {
      edge = head_weight[weight]
      for edge > 0 && connected < 511 {
        mut a := from_node[edge]
        mut b := to_node[edge]
        for leader[a] != a {
          mut prior := leader[a]
          leader[a] = leader[prior]
          a = leader[a]
        }
        for leader[b] != b {
          mut prior := leader[b]
          leader[b] = leader[prior]
          b = leader[b]
        }
        if a != b {
          if size_group[a] < size_group[b] {
            mut swap := a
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
