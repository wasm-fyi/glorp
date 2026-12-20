{.push checks: off.}

var pixels: array[4096, int32]
var weights: array[512, int32]
var group_lo: array[16, int32]
var group_hi: array[16, int32]
var palette: array[16, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 28):
    var index: int32 = 0
    while (index < 512):
      weights[index] = 0
      index = index + 1
    index = 0
    while (index < 4096):
      var x: int32 = index mod 64
      var y: int32 = index div 64
      var r: int32 = (x div 9 + y div 15 + frame * 31 + index mod 5) mod 8
      var g: int32 = (y div 6 + x div 11 + frame * 17 + index mod 7) mod 8
      var b: int32 = (x div 11 + y div 13 + frame * 13 + index mod 3) mod 8
      var packed: int32 = r * 64 + g * 8 + b
      pixels[index] = packed
      weights[packed] = weights[packed] + 1
      index = index + 1
    group_lo[0] = 0
    group_hi[0] = 511
    var groups: int32 = 1
    while (groups < 16):
      var selected: int32 = 0
      var best: int32 = 0
      var group_id: int32 = 0
      while (group_id < groups):
        var lo: int32 = group_lo[group_id]
        var hi: int32 = group_hi[group_id]
        var count: int32 = 0
        var color: int32 = lo
        while (color <= hi):
          count = count + weights[color]
          color = color + 1
        var cost: int32 = count * (hi - lo)
        if (cost > best):
          best = cost
          selected = group_id
        group_id = group_id + 1
      var lo: int32 = group_lo[selected]
      var hi: int32 = group_hi[selected]
      var count: int32 = 0
      var color: int32 = lo
      while (color <= hi):
        count = count + weights[color]
        color = color + 1
      color = lo
      var left_count: int32 = weights[color]
      while (2 * left_count < count and color < hi - 1):
        color = color + 1
        left_count = left_count + weights[color]
      group_hi[selected] = color
      group_lo[groups] = color + 1
      group_hi[groups] = hi
      groups = groups + 1
    var group_id: int32 = 0
    while (group_id < groups):
      var color: int32 = group_lo[group_id]
      var count: int32 = 0
      var sr: int32 = 0
      var sg: int32 = 0
      var sb: int32 = 0
      while (color <= group_hi[group_id]):
        var weight: int32 = weights[color]
        count = count + weight
        sr = sr + weight * (color div 64)
        sg = sg + weight * ((color div 8) mod 8)
        sb = sb + weight * (color mod 8)
        color = color + 1
      palette[group_id] = 0
      if (count > 0):
        palette[group_id] = (sr div count) * 64 + (sg div count) * 8 + sb div count
      digest = mix(digest, palette[group_id])
      group_id = group_id + 1
    index = 0
    while (index < 4096):
      var color: int32 = pixels[index]
      var r: int32 = color div 64
      var g: int32 = (color div 8) mod 8
      var b: int32 = color mod 8
      var distance: int32 = 1000
      var nearest: int32 = 0
      group_id = 0
      while (group_id < groups):
        color = palette[group_id]
        var dr: int32 = r - color div 64
        var dg: int32 = g - (color div 8) mod 8
        var db: int32 = b - color mod 8
        var error_value: int32 = dr * dr * 2 + dg * dg * 3 + db * db
        if (error_value < distance):
          distance = error_value
          nearest = group_id
        group_id = group_id + 1
      digest = mix(digest, nearest)
      index = index + 1
    frame = frame + 1
  return digest
