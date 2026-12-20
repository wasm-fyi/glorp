proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var optimal: array[512, int32]
var next_cost: array[512, int32]
var merged_map: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var project: int32 = 0
  while (project < 48):
    var subset: int32 = 0
    while (subset < 512):
      optimal[subset] = 20000
      subset = subset + 1
    optimal[0] = 0
    var worker: int32 = 0
    while (worker < 57):
      var skills: int32 = (worker * 53 + project * 31 + (worker div 11) * 173) mod 512
      var charge: int32 = 31 + (worker * 71 + project * 13 + (worker div 5) * 19) mod 877
      glorpBulkCopy(addr next_cost[0], addr optimal[0], csize_t(512 * 4))
      subset = 512
      merged_map[0] = skills
      var stride: int32 = 1
      while (stride < 512):
        var added: int32 = 0
        if ((skills div stride) mod 2 == 0):
          added = stride
        subset = 0
        while (subset < stride):
          merged_map[subset + stride] = merged_map[subset] + added
          subset = subset + 1
        stride = stride * 2
      subset = 0
      while (subset < 512):
        var merged: int32 = merged_map[subset]
        var quote: int32 = optimal[subset] + charge
        if (quote < next_cost[merged]):
          next_cost[merged] = quote
        subset = subset + 1
      glorpBulkCopy(addr optimal[0], addr next_cost[0], csize_t(512 * 4))
      subset = 512
      worker = worker + 1
    var bit: int32 = 1
    while (bit < 512):
      subset = 0
      while (subset < 512):
        if ((subset div bit) mod 2 == 0):
          var bigger: int32 = subset + bit
          if (optimal[bigger] < optimal[subset]):
            optimal[subset] = optimal[bigger]
        subset = subset + 1
      bit = bit * 2
    subset = 0
    while (subset < 512):
      digest = mix(digest, optimal[subset])
      subset = subset + 1
    project = project + 1
  return digest
