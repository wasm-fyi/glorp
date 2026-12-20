proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var timestamps: array[192, int32]
var positions: array[192, int32]
var tangent: array[192, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var shaft: int32 = 0
  while (shaft < 36):
    var tick: int32 = 0
    var value: int32 = 2048
    glorpBulkFill(addr tangent[0], 0, csize_t(192 * 4))
    var point: int32 = 0
    while (point < 192):
      tick = tick + 4 + (point * 41 + shaft * 29 + (point div 17) * 11) mod 17
      var speed: int32 = (point * 17 + shaft * 31 + (point div 23) * 7) mod 71 - 30
      value = value + speed
      timestamps[point] = tick
      positions[point] = value
      point = point + 1
    point = 1
    while (point < 191):
      var left: int32 = positions[point] - positions[point - 1]
      var right: int32 = positions[point + 1] - positions[point]
      if (left * right > 0):
        var dtl: int32 = timestamps[point] - timestamps[point - 1]
        var dtr: int32 = timestamps[point + 1] - timestamps[point]
        tangent[point] = (left + right) * 64 div (dtl + dtr)
        var low: int32 = left * 64 div dtl
        var high: int32 = right * 64 div dtr
        if (low < 0):
          low = 0 - low
        if (high < 0):
          high = 0 - high
        if (high < low):
          low = high
        if (tangent[point] > 2 * low):
          tangent[point] = 2 * low
        if (tangent[point] < 0 - 2 * low):
          tangent[point] = 0 - 2 * low
      point = point + 1
    var span: int32 = 0
    var filtered: int32 = positions[0]
    var previous: int32 = positions[0]
    var last_slope: int32 = 0
    tick = timestamps[0]
    while (tick < timestamps[191]):
      while (timestamps[span + 1] <= tick):
        span = span + 1
      var interval: int32 = timestamps[span + 1] - timestamps[span]
      var offset: int32 = (tick - timestamps[span]) * 64 div interval
      var t2: int32 = offset * offset div 64
      var t3: int32 = t2 * offset div 64
      var a: int32 = 2 * t3 - 3 * t2 + 64
      var b: int32 = t3 - 2 * t2 + offset
      var c: int32 = 3 * t2 - 2 * t3
      var d: int32 = t3 - t2
      var left_slope: int32 = tangent[span] * interval div 64
      var right_slope: int32 = tangent[span + 1] * interval div 64
      value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) div 64
      filtered = (3 * filtered + value) div 4
      var slope: int32 = filtered - previous
      var acceleration: int32 = slope - last_slope
      digest = mix(digest, 8192 + filtered * 2 + acceleration)
      previous = filtered
      last_slope = slope
      tick = tick + 3
    shaft = shaft + 1
  return digest
