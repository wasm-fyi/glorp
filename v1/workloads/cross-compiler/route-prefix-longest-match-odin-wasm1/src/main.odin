package main

branch_zero: [8192]i32
branch_one: [8192]i32
gateway: [8192]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  zone: i32 = 0
  for (zone < 32) {
    index: i32 = 0
    for (index < 8192) {
      branch_zero[index] = 0
      branch_one[index] = 0
      gateway[index] = 0
      index = index + 1
    }
    next_node: i32 = 2
    entry_id: i32 = 0
    for (entry_id < 432) {
      address: i32 = (entry_id * 9337 + (entry_id / 17) * 9871 + zone * 9677) % 65536
      length: i32 = 3 + (entry_id * 37 + (entry_id / 23) * 19 + zone * 13) % 14
      cursor: i32 = 1
      power: i32 = 32768
      depth: i32 = 0
      for (depth < length) {
        bit: i32 = (address / power) % 2
        child: i32 = branch_zero[cursor]
        if (bit == 1) {
          child = branch_one[cursor]
        }
        if (child == 0) {
          child = next_node
          next_node = next_node + 1
          if (bit == 0) {
            branch_zero[cursor] = child
          } else {
            branch_one[cursor] = child
          }
        }
        cursor = child
        power = power / 2
        depth = depth + 1
      }
      gateway[cursor] = 1 + (entry_id * 113 + zone * 71) % 251
      entry_id = entry_id + 1
    }
    query_id: i32 = 0
    for (query_id < 3072) {
      address: i32 = (query_id * 9311 + (query_id / 19) * 673 + zone * 397) % 65536
      depth: i32 = 0
      cursor: i32 = 1
      power: i32 = 32768
      selected: i32 = 0
      longest: i32 = 0
      for (cursor > 0 && depth < 16) {
        bit: i32 = (address / power) % 2
        if (bit == 0) {
          cursor = branch_zero[cursor]
        } else {
          cursor = branch_one[cursor]
        }
        depth = depth + 1
        if (cursor > 0) {
          if (gateway[cursor] > 0) {
            selected = gateway[cursor]
            longest = depth
          }
        }
        power = power / 2
      }
      digest = mix(digest, selected * 32 + longest)
      query_id = query_id + 1
    }
    zone = zone + 1
  }
  return digest
}
