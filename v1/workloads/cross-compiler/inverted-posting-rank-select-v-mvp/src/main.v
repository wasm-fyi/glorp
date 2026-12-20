module main

__global (
    posting []int
    block_count []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
@[export: 'benchmark']
fn benchmark() int {
    if posting.len == 0 {
        posting = []int{len: 6144, init: 0}
    }
    if block_count.len == 0 {
        block_count = []int{len: 96, init: 0}
    }
  mut digest := 17
  mut index_id := 0
  for index_id < 32 {
    mut group := 0
    mut total := 0
    for group < 96 {
      block_count[group] = 0
      mut local_pos := 0
      for local_pos < 64 {
        mut doc := group * 64 + local_pos
        mut match_id := 0
        if (doc * 83 + (doc / 17) * 193 + index_id * 71) % 109 < 37 {
          match_id = 1
        }
        posting[doc] = match_id
        block_count[group] = block_count[group] + match_id
        total = total + match_id
        local_pos = local_pos + 1
      }
      group = group + 1
    }
    mut query_id := 0
    for query_id < 3072 {
      mut doc := (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144
      group = doc / 64
      if query_id % 4 == 1 {
        mut difference := 1 - 2 * posting[doc]
        posting[doc] = 1 - posting[doc]
        block_count[group] = block_count[group] + difference
        total = total + difference
      } else if query_id % 4 == 2 {
        mut wanted := 1 + (query_id * 181 + index_id * 173) % total
        group = 0
        mut advancing := 1
        for advancing > 0 {
          if wanted > block_count[group] {
            wanted = wanted - block_count[group]
            group = group + 1
          } else {
            advancing = 0
          }
        }
        doc = group * 64
        for wanted > 0 {
          wanted = wanted - posting[doc]
          doc = doc + 1
        }
        digest = mix(digest, doc - 1)
      } else {
        mut earlier := 0
        mut rank := 0
        for earlier < group {
          rank = rank + block_count[earlier]
          earlier = earlier + 1
        }
        mut cursor := group * 64
        for cursor < doc {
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
