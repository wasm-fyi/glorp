package main

var residual [2304]int32
var queue [48]int32
var parent_node [48]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var network int32 = 0
  for (network < 25) {
    var i int32 = 0
    for (i < 2304) {
      residual[i] = 0
      i = i + 1
    }
    var node_id int32 = 1
    for (node_id < 47) {
      if (node_id < 13) {
        residual[node_id] = 6 + (node_id * 19 + network * 23) % 37
      }
      if (node_id > 34) {
        residual[node_id * 48 + 47] = 9 + (node_id * 43 + network * 11) % 29
      }
      var target int32 = node_id + 1
      for (target < 47) {
        if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1) {
          residual[node_id * 48 + target] = 1 + (node_id * 13 + target * 29 + network * 37) % 24
        }
        target = target + 1
      }
      node_id = node_id + 1
    }
    var total int32 = 0
    var searching int32 = 1
    for (searching > 0) {
      i = 0
      for (i < 48) {
        parent_node[i] = -1
        i = i + 1
      }
      parent_node[0] = 0
      queue[0] = 0
      var read_index int32 = 0
      var write_index int32 = 1
      for (read_index < write_index && parent_node[47] < 0) {
        node_id = queue[read_index]
        var target int32 = 0
        for (target < 48) {
          if (parent_node[target] < 0 && residual[node_id * 48 + target] > 0) {
            parent_node[target] = node_id
            queue[write_index] = target
            write_index = write_index + 1
          }
          target = target + 1
        }
        read_index = read_index + 1
      }
      if (parent_node[47] < 0) {
        searching = 0
      } else {
        var water int32 = 1000
        node_id = 47
        for (node_id > 0) {
          var from_id int32 = parent_node[node_id]
          var capacity int32 = residual[from_id * 48 + node_id]
          if (capacity < water) {
            water = capacity
          }
          node_id = from_id
        }
        node_id = 47
        for (node_id > 0) {
          var from_id int32 = parent_node[node_id]
          var forward_index int32 = from_id * 48 + node_id
          var reverse_index int32 = node_id * 48 + from_id
          residual[forward_index] = residual[forward_index] - water
          residual[reverse_index] = residual[reverse_index] + water
          node_id = from_id
        }
        total = total + water
      }
    }
    digest = mix(digest, total)
    network = network + 1
  }
  return digest
}

func main() {}
