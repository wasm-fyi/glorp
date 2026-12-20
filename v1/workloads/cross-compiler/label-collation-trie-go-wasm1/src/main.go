package main

var children [131072]int32
var counts [8192]int32
var letters [15]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var depot int32 = 0
  for (depot < 12) {
    var pos int32 = 0
    for (pos < 131072) {
      children[pos] = 0
      pos = pos + 1
    }
    var item int32 = 0
    var next_node int32 = 1
    for (item < 512) {
      var length int32 = 5 + (item * 17 + depot) % 8
      pos = 0
      for (pos < length) {
        var symbol int32 = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16
        if (pos < 3) {
          symbol = ((item / 19) * (pos + 7) + depot * 3) % 16
        }
        letters[pos] = symbol
        pos = pos + 1
      }
      var node_id int32 = 0
      pos = 0
      for (pos < length) {
        var edge int32 = node_id * 16 + letters[pos]
        var child int32 = children[edge]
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

func main() {}
