// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
///|
pub fn benchmark() -> Int {
  let children : FixedArray[Int] = FixedArray::make(131072, 0)
  let counts : FixedArray[Int] = FixedArray::make(8192, 0)
  let letters : FixedArray[Int] = FixedArray::make(15, 0)
  let mut digest = 17
  let mut depot = 0
  while (depot < 12) {
    let mut pos = 0
    while (pos < 131072) {
      children[pos] = 0
      pos = pos + 1
    }
    let mut item = 0
    let mut next_node = 1
    while (item < 512) {
      let length = 5 + (item * 17 + depot) % 8
      pos = 0
      while (pos < length) {
        let mut symbol = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16
        if (pos < 3) {
          symbol = ((item / 19) * (pos + 7) + depot * 3) % 16
        }
        letters[pos] = symbol
        pos = pos + 1
      }
      let mut node_id = 0
      pos = 0
      while (pos < length) {
        let edge = node_id * 16 + letters[pos]
        let mut child = children[edge]
        if (child == 0) {
          child = next_node
          next_node = next_node + 1
          children[edge] = child
          counts[child] = 0
        }
        counts[child] = counts[child] + 1
        node_id = child
        pos = pos + 1
      }
      node_id = 0
      pos = 0
      while (pos < length - 2) {
        node_id = children[node_id * 16 + letters[pos]]
        digest = mix(digest, counts[node_id])
        pos = pos + 1
      }
      item = item + 1
    }
    digest = mix(digest, next_node)
    depot = depot + 1
  }
  return digest
}
