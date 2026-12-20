proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var dist: array[768, int32]
var todo: array[768, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Dijkstra routing over a directed cost grid with intermittent blocked roads.

proc relax(here: int32, there: int32, weight: int32): int32 =
  if (todo[there] == 0 and dist[here] + weight < dist[there]):
    dist[there] = dist[here] + weight
  return 0

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var source: int32 = 0
  while (source < 8):
    glorpBulkFill(addr todo[0], 0, csize_t(768 * 4))
    var i: int32 = 0
    while (i < 768):
      dist[i] = 100000
      i = i + 1
    dist[source * 91] = 0
    var work: int32 = 0
    while (work < 768):
      var here: int32 = -1
      var best: int32 = 100000
      i = 0
      while (i < 768):
        if (todo[i] == 0 and dist[i] < best):
          here = i
          best = dist[i]
        i = i + 1
      if (here < 0):
        break
      todo[here] = 1
      var cost: int32 = (here * 97 + source * 11) mod 31
      if (here mod 32 != 0 and cost != 5):
        discard relax(here, here - 1, cost + 1)
      if (here mod 32 != 31 and cost != 7):
        discard relax(here, here + 1, cost + 3)
      if (here >= 32 and cost != 11):
        discard relax(here, here - 32, (cost * 3) mod 19 + 2)
      if (here < 736 and cost != 13):
        discard relax(here, here + 32, (cost * 7) mod 23 + 1)
      work = work + 1
    i = 0
    while (i < 768):
      digest = mix(digest, dist[i])
      i = i + 1
    source = source + 1
  return digest
