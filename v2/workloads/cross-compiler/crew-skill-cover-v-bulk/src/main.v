module main

__global (
    optimal []int
    next_cost []int
    merged_map []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
@[export: 'benchmark']
fn benchmark() int {
    if optimal.len == 0 {
        optimal = []int{len: 512, init: 0}
    }
    if next_cost.len == 0 {
        next_cost = []int{len: 512, init: 0}
    }
    if merged_map.len == 0 {
        merged_map = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut project := 0
  for project < 48 {
    mut subset := 0
    for subset < 512 {
      optimal[subset] = 20000
      subset = subset + 1
    }
    optimal[0] = 0
    mut worker := 0
    for worker < 57 {
      mut skills := (worker * 53 + project * 31 + (worker / 11) * 173) % 512
      mut charge := 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877
      subset = 0
      for subset < 512 {
        next_cost[subset] = optimal[subset]
        subset = subset + 1
      }
      merged_map[0] = skills
      mut stride := 1
      for stride < 512 {
        mut added := 0
        if (skills / stride) % 2 == 0 {
          added = stride
        }
        subset = 0
        for subset < stride {
          merged_map[subset + stride] = merged_map[subset] + added
          subset = subset + 1
        }
        stride = stride * 2
      }
      subset = 0
      for subset < 512 {
        mut merged := merged_map[subset]
        mut quote := optimal[subset] + charge
        if quote < next_cost[merged] {
          next_cost[merged] = quote
        }
        subset = subset + 1
      }
      subset = 0
      for subset < 512 {
        optimal[subset] = next_cost[subset]
        subset = subset + 1
      }
      worker = worker + 1
    }
    mut bit := 1
    for bit < 512 {
      subset = 0
      for subset < 512 {
        if (subset / bit) % 2 == 0 {
          mut bigger := subset + bit
          if optimal[bigger] < optimal[subset] {
            optimal[subset] = optimal[bigger]
          }
        }
        subset = subset + 1
      }
      bit = bit * 2
    }
    subset = 0
    for subset < 512 {
      digest = mix(digest, optimal[subset])
      subset = subset + 1
    }
    project = project + 1
  }
  return digest
}
