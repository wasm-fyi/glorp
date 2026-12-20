package main

incident: [1536]i32
incidence_next: [3072]i32
incidence_item: [3072]i32
forbidden: [128]i32
batch_color: [1536]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  scene: i32 = 0
  for (scene < 32) {
    node_id: i32 = 0
    for (node_id < 1536) {
      incident[node_id] = 0
      node_id = node_id + 1
    }
    color: i32 = 0
    for (color < 128) {
      forbidden[color] = 0
      color = color + 1
    }
    edge: i32 = 0
    for (edge < 1536) {
      first: i32 = (edge * 71 + (edge / 11) * 47 + scene * 29) % 1536
      second: i32 = (first + 1 + (edge * 31 + scene * 17) % 53) % 1536
      side_id: i32 = 0
      for (side_id < 2) {
        node_id = first
        if (side_id == 1) {
          node_id = second
        }
        item: i32 = incident[node_id]
        for (item > 0) {
          prev: i32 = incidence_item[item - 1]
          color = batch_color[prev]
          forbidden[color] = edge + 1
          item = incidence_next[item - 1]
        }
        side_id = side_id + 1
      }
      color = 0
      for (forbidden[color] == edge + 1) {
        color = color + 1
      }
      batch_color[edge] = color
      base: i32 = 2 * edge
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
