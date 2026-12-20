{.push checks: off.}

var label: array[9600, int32]
var size: array[9600, int32]
var mins: array[9600, int32]
var maxs: array[9600, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Union-find labeling of islands in tiled categorical terrain with per-region bounds.

proc root(x: int32): int32 =
  var node: int32 = x
  while (label[node] != node):
    label[node] = label[label[node]]
    node = label[node]
  return node

proc merge(first: int32, second: int32): int32 =
  var a: int32 = root(first)
  var b: int32 = root(second)
  if (a != b):
    if (size[b] > size[a] or (size[b] == size[a] and b < a)):
      var temp: int32 = a
      a = b
      b = temp
    label[b] = a
    size[a] = size[a] + size[b]
    if (mins[b] < mins[a]):
      mins[a] = mins[b]
    if (maxs[b] > maxs[a]):
      maxs[a] = maxs[b]
  return 0

proc land(p: int32, season: int32): int32 =
  var x: int32 = p mod 120
  var y: int32 = p div 120
  return (((x div 9) * (y div 7) * 5 + (x * 79 + y * 43 + season * 37) mod 53) mod 37) div 17

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var season: int32 = 0
  while (season < 30):
    var p: int32 = 0
    while (p < 9600):
      label[p] = p
      size[p] = 1
      mins[p] = p
      maxs[p] = p
      p = p + 1
    p = 0
    while (p < 9600):
      var h: int32 = land(p, season)
      if (h != 0):
        if (p mod 120 != 0 and land(p - 1, season) == h):
          discard merge(p, p - 1)
        if (p >= 120 and land(p - 120, season) == h):
          discard merge(p, p - 120)
      p = p + 1
    p = 0
    while (p < 9600):
      if (land(p, season) != 0):
        var r: int32 = root(p)
        if (p == mins[r]):
          digest = mix(digest, p)
          digest = mix(digest, size[r])
          digest = mix(digest, maxs[r])
      p = p + 1
    season = season + 1
  return digest
