package main

var branch_zero [8192]int32
var branch_one [8192]int32
var gateway [8192]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var zone int32 = 0
  for (zone < 32) {
    var index int32 = 0
    for (index < 8192) {
      branch_zero[index] = 0
      branch_one[index] = 0
      gateway[index] = 0
      index = index + 1
    }
    var next_node int32 = 2
    var entry_id int32 = 0
    for (entry_id < 432) {
      var address int32 = (entry_id * 9337 + (entry_id / 17) * 9871 + zone * 9677) % 65536
      var length int32 = 3 + (entry_id * 37 + (entry_id / 23) * 19 + zone * 13) % 14
      var cursor int32 = 1
      var power int32 = 32768
      var depth int32 = 0
      for (depth < length) {
        var bit int32 = (address / power) % 2
        var child int32 = branch_zero[cursor]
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
    var query_id int32 = 0
    for (query_id < 3072) {
      var address int32 = (query_id * 9311 + (query_id / 19) * 673 + zone * 397) % 65536
      var depth int32 = 0
      var cursor int32 = 1
      var power int32 = 32768
      var selected int32 = 0
      var longest int32 = 0
      for (cursor > 0 && depth < 16) {
        var bit int32 = (address / power) % 2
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

func main() {}
