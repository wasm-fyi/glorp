proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var temperatures: array[2304, int32]
var next_temperature: array[2304, int32]
var conductivity: array[2304, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var experiment: int32 = 0
  while (experiment < 18):
    var cell: int32 = 0
    while (cell < 2304):
      var x: int32 = cell mod 48
      var y: int32 = cell div 48
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) mod 630
      conductivity[cell] = 1 + ((x div 7) * (y div 5) + experiment) mod 4
      cell = cell + 1
    var tick: int32 = 0
    while (tick < 32):
      cell = 0
      while (cell < 2304):
        var x: int32 = cell mod 48
        var y: int32 = cell div 48
        var here: int32 = temperatures[cell]
        var update: int32 = 0
        if (x > 0):
          var conduct: int32 = conductivity[cell] + conductivity[cell - 1]
          update = update + conduct * (temperatures[cell - 1] - here)
        else:
          update = update + 3 * (500 - here)
        if (x < 47):
          var conduct: int32 = conductivity[cell] + conductivity[cell + 1]
          update = update + conduct * (temperatures[cell + 1] - here)
        else:
          update = update + 3 * (800 - here)
        if (y > 0):
          var conduct: int32 = conductivity[cell] + conductivity[cell - 48]
          update = update + conduct * (temperatures[cell - 48] - here)
        else:
          update = update + 2 * (3200 + (tick * experiment + x * 31) mod 440 - here)
        if (y < 47):
          var conduct: int32 = conductivity[cell] + conductivity[cell + 48]
          update = update + conduct * (temperatures[cell + 48] - here)
        else:
          update = update + 2 * (2940 + (x * experiment + tick * 17) mod 390 - here)
        next_temperature[cell] = here + update div 40
        cell = cell + 1
      glorpBulkCopy(addr temperatures[0], addr next_temperature[0], csize_t(2304 * 4))
      cell = 2304
      tick = tick + 1
    cell = 0
    while (cell < 2304):
      digest = mix(digest, temperatures[cell])
      cell = cell + 1
    experiment = experiment + 1
  return digest
