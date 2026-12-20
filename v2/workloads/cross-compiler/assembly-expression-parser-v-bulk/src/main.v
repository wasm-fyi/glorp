module main

__global (
    token_stream []int
    costs []int
    leaves []int
    multiplier []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
@[export: 'benchmark']
fn benchmark() int {
    if token_stream.len == 0 {
        token_stream = []int{len: 8192, init: 0}
    }
    if costs.len == 0 {
        costs = []int{len: 128, init: 0}
    }
    if leaves.len == 0 {
        leaves = []int{len: 128, init: 0}
    }
    if multiplier.len == 0 {
        multiplier = []int{len: 128, init: 0}
    }
  mut digest := 17
  mut plant := 0
  for plant < 30 {
    mut used := 0
    mut batch := 0
    for batch < 128 {
      mut layers := 1 + (batch * 37 + plant * 13) % 9
      mut level := 0
      for level < layers {
        mut count := 1 + (batch * 7 + level * 17 + plant * 13) % 3
        token_stream[used] = 1000 + count
        token_stream[used + 1] = 13 + (batch * 19 + level * 31 + plant * 43) % 113
        used = used + 2
        level = level + 1
      }
      level = layers
      for level > 0 {
        level = level - 1
        token_stream[used] = 21 + (batch * 17 + level * 13 + plant * 37) % 107
        token_stream[used + 1] = 0
        used = used + 2
      }
      batch = batch + 1
    }
    mut pos := 0
    mut depth := 0
    mut most_nested := 0
    mut total_cost := 0
    mut total_leaves := 0
    for pos < used {
      mut token := token_stream[pos]
      if token >= 1000 {
        costs[depth] = 0
        leaves[depth] = 0
        multiplier[depth] = token - 1000
        depth = depth + 1
        if depth > most_nested {
          most_nested = depth
        }
      } else if token == 0 {
        depth = depth - 1
        mut product := costs[depth] * multiplier[depth]
        mut count := leaves[depth] * multiplier[depth]
        if depth == 0 {
          total_cost = total_cost + product
          total_leaves = total_leaves + count
          digest = mix(digest, product)
          digest = mix(digest, count)
        } else {
          costs[depth - 1] = costs[depth - 1] + product
          leaves[depth - 1] = leaves[depth - 1] + count
        }
      } else {
        costs[depth - 1] = costs[depth - 1] + token
        leaves[depth - 1] = leaves[depth - 1] + 1
      }
      pos = pos + 1
    }
    digest = mix(digest, total_cost % 16777213)
    digest = mix(digest, total_leaves)
    digest = mix(digest, most_nested)
    plant = plant + 1
  }
  return digest
}
