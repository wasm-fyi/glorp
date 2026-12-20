// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
///|
pub fn benchmark() -> Int {
  let head_weight : FixedArray[Int] = FixedArray::make(257, 0)
  let next_edge : FixedArray[Int] = FixedArray::make(3073, 0)
  let from_node : FixedArray[Int] = FixedArray::make(3073, 0)
  let to_node : FixedArray[Int] = FixedArray::make(3073, 0)
  let leader : FixedArray[Int] = FixedArray::make(512, 0)
  let size_group : FixedArray[Int] = FixedArray::make(512, 0)
  let mut digest = 17
  let mut district = 0
  while (district < 24) {
    let mut weight = 0
    while (weight < 257) {
      head_weight[weight] = 0
      weight = weight + 1
    }
    let mut node_id = 0
    while (node_id < 512) {
      leader[node_id] = node_id
      size_group[node_id] = 1
      node_id = node_id + 1
    }
    let mut edge = 1
    while (edge <= 3072) {
      let mut from_id = (edge * 31 + (edge / 19) * 71 + district * 43) % 512
      let mut to_id = (from_id + 1 + (edge * 173 + district * 13) % 511) % 512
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
    let mut connected = 0
    let mut total = 0
    weight = 1
    while (weight < 257 && connected < 511) {
      edge = head_weight[weight]
      while (edge > 0 && connected < 511) {
        let mut a = from_node[edge]
        let mut b = to_node[edge]
        while (leader[a] != a) {
          let prior = leader[a]
          leader[a] = leader[prior]
          a = leader[a]
        }
        while (leader[b] != b) {
          let prior = leader[b]
          leader[b] = leader[prior]
          b = leader[b]
        }
        if (a != b) {
          if (size_group[a] < size_group[b]) {
            let swap = a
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
