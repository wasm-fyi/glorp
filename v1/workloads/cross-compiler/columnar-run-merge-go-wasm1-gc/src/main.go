package main

var run_key [4096]int32
var run_amount [4096]int32
var cursors [16]int32
var winners [32]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var day int32 = 0
  for (day < 24) {
    var run_id int32 = 0
    for (run_id < 16) {
      var timestamp int32 = (run_id * 19 + day * 13) % 59
      var index int32 = 0
      for (index < 256) {
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9
        var offset int32 = run_id * 256 + index
        run_key[offset] = timestamp
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1
        index = index + 1
      }
      cursors[run_id] = 0
      winners[16 + run_id] = run_id
      run_id = run_id + 1
    }
    var node_id int32 = 15
    for (node_id > 0) {
      var left int32 = winners[2 * node_id]
      var right int32 = winners[2 * node_id + 1]
      var candidate int32 = right
      if (run_key[256 * left] <= run_key[256 * right]) {
        candidate = left
      }
      winners[node_id] = candidate
      node_id = node_id - 1
    }
    var last_key int32 = 16384
    var quantity int32 = 0
    var input_count int32 = 0
    for (input_count < 4096) {
      run_id = winners[1]
      var cursor int32 = cursors[run_id]
      var offset int32 = run_id * 256 + cursor
      var key int32 = run_key[offset]
      if (key != last_key) {
        if (quantity > 0) {
          digest = mix(digest, last_key)
          digest = mix(digest, quantity)
        }
        last_key = key
        quantity = 0
      }
      quantity = quantity + run_amount[offset]
      digest = mix(digest, run_id)
      cursors[run_id] = cursor + 1
      node_id = (16 + run_id) / 2
      for (node_id > 0) {
        var left int32 = winners[2 * node_id]
        var right int32 = winners[2 * node_id + 1]
        var left_key int32 = 16384
        var right_key int32 = 16384
        var front int32 = cursors[left]
        if (front < 256) {
          left_key = run_key[256 * left + front]
        }
        front = cursors[right]
        if (front < 256) {
          right_key = run_key[256 * right + front]
        }
        var candidate int32 = right
        if (left_key <= right_key) {
          candidate = left
        }
        winners[node_id] = candidate
        node_id = node_id / 2
      }
      input_count = input_count + 1
    }
    digest = mix(digest, last_key)
    digest = mix(digest, quantity)
    day = day + 1
  }
  return digest
}

func main() {}
