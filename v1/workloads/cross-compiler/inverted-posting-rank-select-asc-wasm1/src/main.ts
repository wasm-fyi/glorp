// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
const posting = new StaticArray<i32>(6144);
const block_count = new StaticArray<i32>(96);
export function benchmark(): i32 {
  let digest = 17;
  let index_id = 0;
  while (index_id < 32) {
    let group = 0;
    let total = 0;
    while (group < 96) {
      block_count[group] = 0;
      let local_pos = 0;
      while (local_pos < 64) {
        let doc = group * 64 + local_pos;
        let match_id = 0;
        if ((doc * 83 + (doc / 17) * 193 + index_id * 71) % 109 < 37) {
          match_id = 1;
        }
        posting[doc] = match_id;
        block_count[group] = block_count[group] + match_id;
        total = total + match_id;
        local_pos = local_pos + 1;
      }
      group = group + 1;
    }
    let query_id = 0;
    while (query_id < 3072) {
      let doc = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144;
      group = doc / 64;
      if (query_id % 4 == 1) {
        let difference = 1 - 2 * posting[doc];
        posting[doc] = 1 - posting[doc];
        block_count[group] = block_count[group] + difference;
        total = total + difference;
      } else if (query_id % 4 == 2) {
        let wanted = 1 + (query_id * 181 + index_id * 173) % total;
        group = 0;
        let advancing = 1;
        while (advancing > 0) {
          if (wanted > block_count[group]) {
            wanted = wanted - block_count[group];
            group = group + 1;
          } else {
            advancing = 0;
          }
        }
        doc = group * 64;
        while (wanted > 0) {
          wanted = wanted - posting[doc];
          doc = doc + 1;
        }
        digest = mix(digest, doc - 1);
      } else {
        let earlier = 0;
        let rank = 0;
        while (earlier < group) {
          rank = rank + block_count[earlier];
          earlier = earlier + 1;
        }
        let cursor = group * 64;
        while (cursor < doc) {
          rank = rank + posting[cursor];
          cursor = cursor + 1;
        }
        digest = mix(digest, rank);
      }
      query_id = query_id + 1;
    }
    digest = mix(digest, total);
    index_id = index_id + 1;
  }
  return digest;
}
