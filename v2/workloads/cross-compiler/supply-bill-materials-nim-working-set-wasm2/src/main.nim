proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var required: array[512, int32]
var stock: array[512, int32]
var ordered: array[512, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var forecast: int32 = 0
  while (forecast < 40):
    glorpBulkFill(addr ordered[0], 0, csize_t(512 * 4))
    var item: int32 = 0
    while (item < 512):
      required[item] = 0
      if (item > 463):
        required[item] = 20 + (item * 71 + forecast * 31) mod 127
      stock[item] = (item * 31 + (item div 19) * 17 + forecast * 43) mod 93
      item = item + 1
    item = 512
    while (item > 0):
      item = item - 1
      var missing: int32 = required[item] - stock[item]
      if (missing > 0):
        var lot: int32 = 3 + (item * 13 + forecast * 11) mod 41
        var amount: int32 = ((missing + lot - 1) div lot) * lot
        ordered[item] = amount mod 1000003
        if (item > 0):
          var requirement: int32 = 0
          var count: int32 = 1 + (item * 97 + forecast * 31) mod 5
          while (requirement < count):
            var component_id: int32 = (item * (17 + requirement * 31) + forecast * 19 + (item div 11) * 7) mod item
            var units: int32 = 1 + (item * 31 + requirement * 7 + forecast) mod 5
            var projected: int32 = required[component_id] + amount * units
            if (projected > 8000000):
              projected = 8000000
            required[component_id] = projected
            requirement = requirement + 1
    item = 0
    while (item < 512):
      digest = mix(digest, ordered[item])
      item = item + 1
    forecast = forecast + 1
  return digest
