package main

children: [131072]i32
counts: [8192]i32
letters: [15]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  depot: i32 = 0
  for (depot < 12) {
    pos: i32 = 0
    for (pos < 131072) {
      children[pos] = 0
      pos = pos + 1
    }
    item: i32 = 0
    next_node: i32 = 1
    for (item < 512) {
      length: i32 = 5 + (item * 17 + depot) % 8
      pos = 0
      for (pos < length) {
        symbol: i32 = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16
        if (pos < 3) {
          symbol = ((item / 19) * (pos + 7) + depot * 3) % 16
        }
        letters[pos] = symbol
        pos = pos + 1
      }
      node_id: i32 = 0
      pos = 0
      for (pos < length) {
        edge: i32 = node_id * 16 + letters[pos]
        child: i32 = children[edge]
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
      for (pos < length - 2) {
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
