package main

var posting [6144]int32
var block_count [96]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var index_id int32 = 0
  for (index_id < 32) {
    var group int32 = 0
    var total int32 = 0
    for (group < 96) {
      block_count[group] = 0
      var local_pos int32 = 0
      for (local_pos < 64) {
        var doc int32 = group * 64 + local_pos
        var match_id int32 = 0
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
    var query_id int32 = 0
    for (query_id < 3072) {
      var doc int32 = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144
      group = doc / 64
      if (query_id % 4 == 1) {
        var difference int32 = 1 - 2 * posting[doc]
        posting[doc] = 1 - posting[doc]
        block_count[group] = block_count[group] + difference
        total = total + difference
      } else if (query_id % 4 == 2) {
        var wanted int32 = 1 + (query_id * 181 + index_id * 173) % total
        group = 0
        var advancing int32 = 1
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
        var earlier int32 = 0
        var rank int32 = 0
        for (earlier < group) {
          rank = rank + block_count[earlier]
          earlier = earlier + 1
        }
        var cursor int32 = group * 64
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

func main() {}
