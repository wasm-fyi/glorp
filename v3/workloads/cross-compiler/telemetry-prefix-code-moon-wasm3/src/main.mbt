// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
///|
pub fn benchmark() -> Int {
  let weights : FixedArray[Int] = FixedArray::make(128, 0)
  let parent_node : FixedArray[Int] = FixedArray::make(128, 0)
  let left_child : FixedArray[Int] = FixedArray::make(128, 0)
  let right_child : FixedArray[Int] = FixedArray::make(128, 0)
  let active : FixedArray[Int] = FixedArray::make(128, 0)
  let path_bits : FixedArray[Int] = FixedArray::make(64, 0)
  let symbols : FixedArray[Int] = FixedArray::make(1024, 0)
  let mut digest = 17
  let mut segment = 0
  while (segment < 30) {
    let mut i = 0
    while (i < 128) {
      active[i] = 0
      weights[i] = 0
      parent_node[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 1024) {
      let mut symbol = (i * 71 + segment * 17 + (i / 19) * 13) % 64
      if (i % 7 < 4) {
        symbol = (i * 3 + segment * 11 + (i / 13) * 17) % 19
      }
      symbols[i] = symbol
      weights[symbol] = weights[symbol] + 1
      active[symbol] = 1
      i = i + 1
    }
    let mut used = 64
    let mut creating = 1
    let mut root = 0
    while (creating > 0) {
      let mut first = 128
      let mut second = 128
      let mut first_cost = 2048
      let mut second_cost = 2048
      i = 0
      while (i < used) {
        if (active[i] == 1) {
          let cost = weights[i]
          if (cost < first_cost) {
            second_cost = first_cost
            second = first
            first_cost = cost
            first = i
          } else if (cost < second_cost) {
            second_cost = cost
            second = i
          }
        }
        i = i + 1
      }
      if (second == 128) {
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
    let mut bit_count = 0
    i = 0
    while (i < 1024) {
      let symbol = symbols[i]
      let mut depth = 0
      let mut node_id = symbol
      while (node_id != root) {
        let parent = parent_node[node_id]
        let mut branch = 0
        if (right_child[parent] == node_id) {
          branch = 1
        }
        path_bits[depth] = branch
        depth = depth + 1
        node_id = parent
      }
      bit_count = bit_count + depth
      node_id = root
      while (depth > 0) {
        depth = depth - 1
        if (path_bits[depth] == 0) {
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
