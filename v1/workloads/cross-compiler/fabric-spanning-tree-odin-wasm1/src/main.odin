package main

head_weight: [257]i32
next_edge: [3073]i32
from_node: [3073]i32
to_node: [3073]i32
leader: [512]i32
size_group: [512]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  district: i32 = 0
  for (district < 24) {
    weight: i32 = 0
    for (weight < 257) {
      head_weight[weight] = 0
      weight = weight + 1
    }
    node_id: i32 = 0
    for (node_id < 512) {
      leader[node_id] = node_id
      size_group[node_id] = 1
      node_id = node_id + 1
    }
    edge: i32 = 1
    for (edge <= 3072) {
      from_id: i32 = (edge * 31 + (edge / 19) * 71 + district * 43) % 512
      to_id: i32 = (from_id + 1 + (edge * 173 + district * 13) % 511) % 512
      weight = 1 + (edge * 97 + (edge / 37) * 29 + district * 137) % 256
      if (edge <= 512) {
        from_id = edge - 1
        to_id = edge % 512
      }
      from_node[edge] = from_id
      to_node[edge] = to_id
      next_edge[edge] = head_weight[weight]
      head_weight[weight] = edge
      edge = edge + 1
    }
    connected: i32 = 0
    total: i32 = 0
    weight = 1
    for (weight < 257 && connected < 511) {
      edge = head_weight[weight]
      for (edge > 0 && connected < 511) {
        a: i32 = from_node[edge]
        b: i32 = to_node[edge]
        for (leader[a] != a) {
          prior: i32 = leader[a]
          leader[a] = leader[prior]
          a = leader[a]
        }
        for (leader[b] != b) {
          prior: i32 = leader[b]
          leader[b] = leader[prior]
          b = leader[b]
        }
        if (a != b) {
          if (size_group[a] < size_group[b]) {
            swap: i32 = a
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
