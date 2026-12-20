package main

var node_a [768]int32
var node_b [768]int32
var gate_kind [768]int32
var levels [768]int32
var previous [768]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var board int32 = 0
  for (board < 24) {
    var node_id int32 = 0
    for (node_id < 768) {
      previous[node_id] = 2
      if (node_id >= 32) {
        node_a[node_id] = (node_id * 17 + (node_id / 31) * 73 + board * 19) % node_id
        node_b[node_id] = (node_id * 71 + (node_id / 17) * 31 + board * 43) % node_id
        gate_kind[node_id] = (node_id * 17 + board * 13) % 5
      }
      node_id = node_id + 1
    }
    var pattern int32 = 0
    for (pattern < 96) {
      node_id = 0
      for (node_id < 32) {
        var seed int32 = (node_id * 13 + pattern * (31 + node_id % 7) + board * 19) % 43
        levels[node_id] = seed % 2
        if (seed < 7) {
          levels[node_id] = 2
        }
        node_id = node_id + 1
      }
      for (node_id < 768) {
        var i int32 = node_a[node_id]
        var j int32 = node_b[node_id]
        var a int32 = levels[i]
        var b int32 = levels[j]
        var op int32 = gate_kind[node_id]
        var value int32 = 2
        if (op == 0) {
          if (a == 0 || b == 0) {
            value = 0
          } else if (a == 1 && b == 1) {
            value = 1
          }
        } else if (op == 1) {
          if (a == 1 || b == 1) {
            value = 1
          } else if (a == 0 && b == 0) {
            value = 0
          }
        } else if (op == 2) {
          if (a < 2 && b < 2) {
            value = (a + b) % 2
          }
        } else if (op == 3) {
          if (a < 2) {
            value = 1 - a
          }
        } else {
          if (a == b) {
            value = a
          }
        }
        levels[node_id] = value
        if (node_id >= 704 && value != previous[node_id]) {
          digest = mix(digest, node_id * 3 + value)
        }
        previous[node_id] = value
        node_id = node_id + 1
      }
      digest = mix(digest, pattern)
      pattern = pattern + 1
    }
    board = board + 1
  }
  return digest
}

func main() {}
