package main

posting: [6144]i32
block_count: [96]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  index_id: i32 = 0
  for (index_id < 32) {
    group: i32 = 0
    total: i32 = 0
    for (group < 96) {
      block_count[group] = 0
      local_pos: i32 = 0
      for (local_pos < 64) {
        doc: i32 = group * 64 + local_pos
        match_id: i32 = 0
        if ((doc * 83 + (doc / 17) * 193 + index_id * 71) % 109 < 37) {
          match_id = 1
        }
        posting[doc] = match_id
        block_count[group] = block_count[group] + match_id
        total = total + match_id
        local_pos = local_pos + 1
      }
      group = group + 1
    }
    query_id: i32 = 0
    for (query_id < 3072) {
      doc: i32 = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144
      group = doc / 64
      if (query_id % 4 == 1) {
        difference: i32 = 1 - 2 * posting[doc]
        posting[doc] = 1 - posting[doc]
        block_count[group] = block_count[group] + difference
        total = total + difference
      } else if (query_id % 4 == 2) {
        wanted: i32 = 1 + (query_id * 181 + index_id * 173) % total
        group = 0
        advancing: i32 = 1
        for (advancing > 0) {
          if (wanted > block_count[group]) {
            wanted = wanted - block_count[group]
            group = group + 1
          } else {
            advancing = 0
          }
        }
        doc = group * 64
        for (wanted > 0) {
          wanted = wanted - posting[doc]
          doc = doc + 1
        }
        digest = mix(digest, doc - 1)
      } else {
        earlier: i32 = 0
        rank: i32 = 0
        for (earlier < group) {
          rank = rank + block_count[earlier]
          earlier = earlier + 1
        }
        cursor: i32 = group * 64
        for (cursor < doc) {
          rank = rank + posting[cursor]
          cursor = cursor + 1
        }
        digest = mix(digest, rank)
      }
      query_id = query_id + 1
    }
    digest = mix(digest, total)
    index_id = index_id + 1
  }
  return digest
}
