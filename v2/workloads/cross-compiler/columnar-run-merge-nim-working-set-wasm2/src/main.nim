proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var run_key: array[4096, int32]
var run_amount: array[4096, int32]
var cursors: array[16, int32]
var winners: array[32, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var day: int32 = 0
  while (day < 24):
    glorpBulkFill(addr cursors[0], 0, csize_t(16 * 4))
    var run_id: int32 = 0
    while (run_id < 16):
      var timestamp: int32 = (run_id * 19 + day * 13) mod 59
      var index: int32 = 0
      while (index < 256):
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index div 19) * 13) mod 9
        var offset: int32 = run_id * 256 + index
        run_key[offset] = timestamp
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) mod 101 + 1
        index = index + 1
      winners[16 + run_id] = run_id
      run_id = run_id + 1
    var node_id: int32 = 15
    while (node_id > 0):
      var left: int32 = winners[2 * node_id]
      var right: int32 = winners[2 * node_id + 1]
      var candidate: int32 = right
      if (run_key[256 * left] <= run_key[256 * right]):
        candidate = left
      winners[node_id] = candidate
      node_id = node_id - 1
    var last_key: int32 = 16384
    var quantity: int32 = 0
    var input_count: int32 = 0
    while (input_count < 4096):
      run_id = winners[1]
      var cursor: int32 = cursors[run_id]
      var offset: int32 = run_id * 256 + cursor
      var key: int32 = run_key[offset]
      if (key != last_key):
        if (quantity > 0):
          digest = mix(digest, last_key)
          digest = mix(digest, quantity)
        last_key = key
        quantity = 0
      quantity = quantity + run_amount[offset]
      digest = mix(digest, run_id)
      cursors[run_id] = cursor + 1
      node_id = (16 + run_id) div 2
      while (node_id > 0):
        var left: int32 = winners[2 * node_id]
        var right: int32 = winners[2 * node_id + 1]
        var left_key: int32 = 16384
        var right_key: int32 = 16384
        var front: int32 = cursors[left]
        if (front < 256):
          left_key = run_key[256 * left + front]
        front = cursors[right]
        if (front < 256):
          right_key = run_key[256 * right + front]
        var candidate: int32 = right
        if (left_key <= right_key):
          candidate = left
        winners[node_id] = candidate
        node_id = node_id div 2
      input_count = input_count + 1
    digest = mix(digest, last_key)
    digest = mix(digest, quantity)
    day = day + 1
  return digest
