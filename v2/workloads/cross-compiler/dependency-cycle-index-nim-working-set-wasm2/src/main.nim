proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var inputs: array[2048, int32]
var rev_start: array[513, int32]
var reverse_next: array[513, int32]
var reverse_edge: array[2048, int32]
var visited: array[512, int32]
var component_label: array[512, int32]
var vertex_stack: array[512, int32]
var edge_stack: array[512, int32]
var finish_order: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var repository: int32 = 0
  while (repository < 24):
    var vertex: int32 = 0
    while (vertex <= 512):
      rev_start[vertex] = 0
      vertex = vertex + 1
    glorpBulkFill(addr visited[0], 0, csize_t(512 * 4))
    glorpBulkFill(addr component_label[0], 0, csize_t(512 * 4))
    vertex = 0
    while (vertex < 512):
      var j: int32 = 0
      while (j < 4):
        var target: int32 = (vertex div 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) mod 32
        if (j == 3 and vertex < 480 and (vertex + repository) mod 19 == 0):
          target = target + 32
        inputs[vertex * 4 + j] = target
        rev_start[target + 1] = rev_start[target + 1] + 1
        j = j + 1
      vertex = vertex + 1
    vertex = 0
    while (vertex < 512):
      rev_start[vertex + 1] = rev_start[vertex + 1] + rev_start[vertex]
      reverse_next[vertex] = rev_start[vertex]
      vertex = vertex + 1
    var edge: int32 = 0
    while (edge < 2048):
      var target: int32 = inputs[edge]
      var slot: int32 = reverse_next[target]
      reverse_edge[slot] = edge div 4
      reverse_next[target] = slot + 1
      edge = edge + 1
    var finished: int32 = 0
    var root: int32 = 0
    while (root < 512):
      if (visited[root] == 0):
        visited[root] = 1
        vertex_stack[0] = root
        edge_stack[0] = 0
        var depth: int32 = 1
        while (depth > 0):
          vertex = vertex_stack[depth - 1]
          var probe: int32 = edge_stack[depth - 1]
          if (probe == 4):
            finish_order[finished] = vertex
            finished = finished + 1
            depth = depth - 1
          else:
            edge_stack[depth - 1] = probe + 1
            var target: int32 = inputs[vertex * 4 + probe]
            if (visited[target] == 0):
              visited[target] = 1
              vertex_stack[depth] = target
              edge_stack[depth] = 0
              depth = depth + 1
      root = root + 1
    var group: int32 = 1
    while (finished > 0):
      finished = finished - 1
      root = finish_order[finished]
      if (component_label[root] == 0):
        component_label[root] = group
        vertex_stack[0] = root
        var depth: int32 = 1
        var size: int32 = 0
        var smallest: int32 = root
        while (depth > 0):
          depth = depth - 1
          vertex = vertex_stack[depth]
          size = size + 1
          if (vertex < smallest):
            smallest = vertex
          edge = rev_start[vertex]
          var limit: int32 = rev_start[vertex + 1]
          while (edge < limit):
            var target: int32 = reverse_edge[edge]
            if (component_label[target] == 0):
              component_label[target] = group
              vertex_stack[depth] = target
              depth = depth + 1
            edge = edge + 1
        component_label[smallest] = 512 + size * 1024
        group = group + 1
    vertex = 0
    while (vertex < 512):
      if (component_label[vertex] > 512):
        var encoded: int32 = component_label[vertex]
        digest = mix(digest, vertex)
        digest = mix(digest, encoded div 1024)
      vertex = vertex + 1
    repository = repository + 1
  return digest
