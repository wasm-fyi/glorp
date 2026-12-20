proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var consumers: array[3072, int32]
var edge_next: array[3072, int32]
var head_out: array[1024, int32]
var indegree: array[1024, int32]
var earliest: array[1024, int32]
var durations: array[1024, int32]
var pending: array[1024, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Resolves render-pass prerequisites into execution order and computes the resource graph critical path.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var scene: int32 = 0
  while (scene < 32):
    glorpBulkFill(addr head_out[0], 0, csize_t(1024 * 4))
    glorpBulkFill(addr indegree[0], 0, csize_t(1024 * 4))
    glorpBulkFill(addr earliest[0], 0, csize_t(1024 * 4))
    var pass_id: int32 = 0
    while (pass_id < 1024):
      durations[pass_id] = 1 + (pass_id * 19 + (pass_id div 17) * 31 + scene * 13) mod 57
      pass_id = pass_id + 1
    var edge: int32 = 0
    pass_id = 1
    while (pass_id < 1024):
      var count: int32 = 1 + (pass_id * 31 + scene * 11) mod 3
      var j: int32 = 0
      while (j < count):
        var producer: int32 = (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id div 31) * 11) mod pass_id
        consumers[edge] = pass_id
        edge_next[edge] = head_out[producer]
        head_out[producer] = edge + 1
        indegree[pass_id] = indegree[pass_id] + 1
        edge = edge + 1
        j = j + 1
      pass_id = pass_id + 1
    var read_index: int32 = 0
    var write_index: int32 = 1
    pending[0] = 0
    while (read_index < write_index):
      pass_id = pending[read_index]
      edge = head_out[pass_id]
      var finish: int32 = earliest[pass_id] + durations[pass_id]
      while (edge > 0):
        var consumer: int32 = consumers[edge - 1]
        if (finish > earliest[consumer]):
          earliest[consumer] = finish
        indegree[consumer] = indegree[consumer] - 1
        if (indegree[consumer] == 0):
          pending[write_index] = consumer
          write_index = write_index + 1
        edge = edge_next[edge - 1]
      read_index = read_index + 1
    pass_id = 0
    while (pass_id < 1024):
      digest = mix(digest, earliest[pass_id])
      pass_id = pass_id + 1
    digest = mix(digest, write_index)
    scene = scene + 1
  return digest
