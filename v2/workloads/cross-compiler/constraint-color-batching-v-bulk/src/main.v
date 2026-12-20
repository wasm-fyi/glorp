module main

__global (
    incident []int
    incidence_next []int
    incidence_item []int
    forbidden []int
    batch_color []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
@[export: 'benchmark']
fn benchmark() int {
    if incident.len == 0 {
        incident = []int{len: 1536, init: 0}
    }
    if incidence_next.len == 0 {
        incidence_next = []int{len: 3072, init: 0}
    }
    if incidence_item.len == 0 {
        incidence_item = []int{len: 3072, init: 0}
    }
    if forbidden.len == 0 {
        forbidden = []int{len: 128, init: 0}
    }
    if batch_color.len == 0 {
        batch_color = []int{len: 1536, init: 0}
    }
  mut digest := 17
  mut scene := 0
  for scene < 32 {
    mut node_id := 0
    for node_id < 1536 {
      incident[node_id] = 0
      node_id = node_id + 1
    }
    mut color := 0
    for color < 128 {
      forbidden[color] = 0
      color = color + 1
    }
    mut edge := 0
    for edge < 1536 {
      mut first := (edge * 71 + (edge / 11) * 47 + scene * 29) % 1536
      mut second := (first + 1 + (edge * 31 + scene * 17) % 53) % 1536
      mut side_id := 0
      for side_id < 2 {
        node_id = first
        if side_id == 1 {
          node_id = second
        }
        mut item := incident[node_id]
        for item > 0 {
          mut prev := incidence_item[item - 1]
          color = batch_color[prev]
          forbidden[color] = edge + 1
          item = incidence_next[item - 1]
        }
        side_id = side_id + 1
      }
      color = 0
      for forbidden[color] == edge + 1 {
        color = color + 1
      }
      batch_color[edge] = color
      mut base := 2 * edge
      incidence_item[base] = edge
      incidence_item[base + 1] = edge
      incidence_next[base] = incident[first]
      incidence_next[base + 1] = incident[second]
      incident[first] = base + 1
      incident[second] = base + 2
      digest = mix(digest, color)
      edge = edge + 1
    }
    scene = scene + 1
  }
  return digest
}
