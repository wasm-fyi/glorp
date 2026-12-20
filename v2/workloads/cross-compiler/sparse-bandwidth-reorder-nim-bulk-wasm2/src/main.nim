proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var head_edge: array[384, int32]
var edge_next: array[3072, int32]
var target_node: array[3072, int32]
var degrees: array[384, int32]
var order_id: array[384, int32]
var queue: array[384, int32]
var candidates: array[384, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var mesh_case: int32 = 0
  while (mesh_case < 24):
    glorpBulkFill(addr head_edge[0], 0, csize_t(384 * 4))
    glorpBulkFill(addr degrees[0], 0, csize_t(384 * 4))
    glorpBulkFill(addr order_id[0], -1, csize_t(384 * 4))
    var vertex: int32 = 384
    var edge: int32 = 0
    vertex = 0
    while (vertex < 384):
      var side_no: int32 = 0
      while (side_no < 3):
        var destination: int32 = (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) mod 79) mod 384
        if (side_no == 0):
          destination = (vertex + 1) mod 384
        target_node[edge] = destination
        edge_next[edge] = head_edge[vertex]
        head_edge[vertex] = edge + 1
        target_node[edge + 1] = vertex
        edge_next[edge + 1] = head_edge[destination]
        head_edge[destination] = edge + 2
        degrees[vertex] = degrees[vertex] + 1
        degrees[destination] = degrees[destination] + 1
        edge = edge + 2
        side_no = side_no + 1
      vertex = vertex + 1
    var root: int32 = 0
    vertex = 1
    while (vertex < 384):
      if (degrees[vertex] < degrees[root]):
        root = vertex
      vertex = vertex + 1
    var read_index: int32 = 0
    var write_index: int32 = 1
    order_id[root] = 0
    queue[0] = root
    while (read_index < write_index):
      vertex = queue[read_index]
      edge = head_edge[vertex]
      var candidate_count: int32 = 0
      while (edge > 0):
        var neighbor: int32 = target_node[edge - 1]
        if (order_id[neighbor] < 0):
          order_id[neighbor] = 0
          var position: int32 = candidate_count
          var key: int32 = degrees[neighbor] * 384 + neighbor
          var sorting: int32 = 1
          while (position > 0 and sorting > 0):
            var previous_id: int32 = candidates[position - 1]
            if (degrees[previous_id] * 384 + previous_id > key):
              candidates[position] = previous_id
              position = position - 1
            else:
              sorting = 0
          candidates[position] = neighbor
          candidate_count = candidate_count + 1
        edge = edge_next[edge - 1]
      var i: int32 = 0
      while (i < candidate_count):
        var neighbor: int32 = candidates[i]
        order_id[neighbor] = write_index
        queue[write_index] = neighbor
        write_index = write_index + 1
        i = i + 1
      read_index = read_index + 1
    var prior_width: int32 = 0
    var reordered_width: int32 = 0
    var distance_sum: int32 = 0
    vertex = 0
    while (vertex < 384):
      edge = head_edge[vertex]
      while (edge > 0):
        var neighbor: int32 = target_node[edge - 1]
        var old_delta: int32 = vertex - neighbor
        var new_delta: int32 = order_id[vertex] - order_id[neighbor]
        if (old_delta < 0):
          old_delta = 0 - old_delta
        if (new_delta < 0):
          new_delta = 0 - new_delta
        if (old_delta > prior_width):
          prior_width = old_delta
        if (new_delta > reordered_width):
          reordered_width = new_delta
        distance_sum = distance_sum + new_delta
        edge = edge_next[edge - 1]
      vertex = vertex + 1
    digest = mix(digest, prior_width)
    digest = mix(digest, reordered_width)
    digest = mix(digest, distance_sum)
    mesh_case = mesh_case + 1
  return digest
