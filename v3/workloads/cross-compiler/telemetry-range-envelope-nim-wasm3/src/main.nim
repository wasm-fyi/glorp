{.push checks: off.}

var floor_tree: array[4096, int32]
var ceil_tree: array[4096, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var station: int32 = 0
  while (station < 28):
    var pos: int32 = 0
    while (pos < 2048):
      var value: int32 = (pos * 113 + (pos div 31) * 73 + station * 19) mod 2048
      floor_tree[pos + 2048] = value
      ceil_tree[pos + 2048] = value
      pos = pos + 1
    pos = 2047
    while (pos > 0):
      var lo: int32 = floor_tree[2 * pos]
      var hi: int32 = ceil_tree[2 * pos]
      if (floor_tree[2 * pos + 1] < lo):
        lo = floor_tree[2 * pos + 1]
      if (ceil_tree[2 * pos + 1] > hi):
        hi = ceil_tree[2 * pos + 1]
      floor_tree[pos] = lo
      ceil_tree[pos] = hi
      pos = pos - 1
    var operation: int32 = 0
    while (operation < 4096):
      if (operation mod 3 == 0):
        pos = 2048 + (operation * 73 + station * 19) mod 2048
        var value: int32 = (operation * 29 + station * 131 + (operation div 13) * 337) mod 2048
        floor_tree[pos] = value
        ceil_tree[pos] = value
        pos = pos div 2
        while (pos > 0):
          var lo: int32 = floor_tree[2 * pos]
          var hi: int32 = ceil_tree[2 * pos]
          if (floor_tree[2 * pos + 1] < lo):
            lo = floor_tree[2 * pos + 1]
          if (ceil_tree[2 * pos + 1] > hi):
            hi = ceil_tree[2 * pos + 1]
          floor_tree[pos] = lo
          ceil_tree[pos] = hi
          pos = pos div 2
      else:
        var left: int32 = (operation * 79 + station * 89 + (operation div 17) * 189) mod 1976
        var right: int32 = left + 2 + (operation * 13 + station * 17) mod 71
        left = left + 2048
        right = right + 2048
        var low: int32 = 2048
        var high: int32 = 0
        while (left < right):
          if (left mod 2 == 1):
            if (floor_tree[left] < low):
              low = floor_tree[left]
            if (ceil_tree[left] > high):
              high = ceil_tree[left]
            left = left + 1
          if (right mod 2 == 1):
            right = right - 1
            if (floor_tree[right] < low):
              low = floor_tree[right]
            if (ceil_tree[right] > high):
              high = ceil_tree[right]
          left = left div 2
          right = right div 2
        digest = mix(digest, high)
        digest = mix(digest, low)
      operation = operation + 1
    station = station + 1
  return digest
