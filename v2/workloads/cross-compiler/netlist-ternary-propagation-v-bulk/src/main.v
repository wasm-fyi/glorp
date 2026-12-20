module main

__global (
    node_a []int
    node_b []int
    gate_kind []int
    levels []int
    previous []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.
@[export: 'benchmark']
fn benchmark() int {
    if node_a.len == 0 {
        node_a = []int{len: 768, init: 0}
    }
    if node_b.len == 0 {
        node_b = []int{len: 768, init: 0}
    }
    if gate_kind.len == 0 {
        gate_kind = []int{len: 768, init: 0}
    }
    if levels.len == 0 {
        levels = []int{len: 768, init: 0}
    }
    if previous.len == 0 {
        previous = []int{len: 768, init: 0}
    }
  mut digest := 17
  mut board := 0
  for board < 24 {
    mut node_id := 0
    for node_id < 768 {
      previous[node_id] = 2
      if node_id >= 32 {
        node_a[node_id] = (node_id * 17 + (node_id / 31) * 73 + board * 19) % node_id
        node_b[node_id] = (node_id * 71 + (node_id / 17) * 31 + board * 43) % node_id
        gate_kind[node_id] = (node_id * 17 + board * 13) % 5
      }
      node_id = node_id + 1
    }
    mut pattern := 0
    for pattern < 96 {
      node_id = 0
      for node_id < 32 {
        mut seed := (node_id * 13 + pattern * (31 + node_id % 7) + board * 19) % 43
        levels[node_id] = seed % 2
        if seed < 7 {
          levels[node_id] = 2
        }
        node_id = node_id + 1
      }
      for node_id < 768 {
        mut i := node_a[node_id]
        mut j := node_b[node_id]
        mut a := levels[i]
        mut b := levels[j]
        mut op := gate_kind[node_id]
        mut value := 2
        if op == 0 {
          if a == 0 || b == 0 {
            value = 0
          } else if a == 1 && b == 1 {
            value = 1
          }
        } else if op == 1 {
          if a == 1 || b == 1 {
            value = 1
          } else if a == 0 && b == 0 {
            value = 0
          }
        } else if op == 2 {
          if a < 2 && b < 2 {
            value = (a + b) % 2
          }
        } else if op == 3 {
          if a < 2 {
            value = 1 - a
          }
        } else {
          if a == b {
            value = a
          }
        }
        levels[node_id] = value
        if node_id >= 704 && value != previous[node_id] {
          digest = mix(digest, node_id * 3 + value)
        }
        previous[node_id] = value
        node_id = node_id + 1
      }
      digest = mix(digest, pattern)
      pattern = pattern + 1
    }
    board = board + 1
  }
  return digest
}
