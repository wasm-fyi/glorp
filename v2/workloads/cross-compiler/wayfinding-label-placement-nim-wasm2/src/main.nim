{.push checks: off.}

var occupancy: array[3072, int32]
var weight_map: array[3072, int32]
var feature_x: array[176, int32]
var feature_y: array[176, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var map_tile: int32 = 0
  while (map_tile < 18):
    zeroMem(addr occupancy[0], sizeof(occupancy))
    var pos: int32 = 0
    while (pos < 3072):
      var col: int32 = pos mod 64
      var row: int32 = pos div 64
      weight_map[pos] = (col * 17 + row * 29 + map_tile * 47 + (col div 7) * (row div 5) * 13) mod 11
      pos = pos + 1
    var feature: int32 = 0
    while (feature < 176):
      var x: int32 = (feature * 73 + (feature div 13) * map_tile * 17 + map_tile * 19) mod 64
      var y: int32 = (feature * 31 + (feature div 11) * map_tile * 17 + map_tile * 73) mod 48
      if ((feature + map_tile) mod 5 < 3):
        x = 21 + (feature * 97 + map_tile * 17) mod 24
        y = 12 + (feature * 53 + map_tile * 43) mod 21
      feature_x[feature] = x
      feature_y[feature] = y
      occupancy[y * 64 + x] = occupancy[y * 64 + x] + 1
      feature = feature + 1
    feature = 0
    while (feature < 176):
      var width: int32 = 4 + (feature * 13 + map_tile * 17) mod 18
      var height: int32 = 2 + (feature * 43 + map_tile * 31) mod 5
      var chosen: int32 = 8
      var best_x: int32 = 0
      var best_y: int32 = 0
      var winning: int32 = 1000000
      var anchor: int32 = 0
      while (anchor < 8):
        var left: int32 = feature_x[feature]
        var top: int32 = feature_y[feature]
        if (anchor mod 4 == 0):
          left = left + 2
        elif (anchor mod 4 == 1):
          left = left - width - 1
        elif (anchor mod 4 == 2):
          left = left - width div 2
        else:
          left = left - width div 3
        if (anchor < 4):
          top = top + 1
        else:
          top = top - height - 1
        if (left >= 0 and top >= 0 and left + width <= 64 and top + height <= 48):
          var score: int32 = anchor
          var row: int32 = 0
          while (row < height):
            var col: int32 = 0
            while (col < width):
              pos = (top + row) * 64 + left + col
              score = score + weight_map[pos] + occupancy[pos] * 31
              col = col + 1
            row = row + 1
          if (score < winning):
            winning = score
            chosen = anchor
            best_x = left
            best_y = top
        anchor = anchor + 1
      digest = mix(digest, chosen)
      if (chosen < 8):
        var row: int32 = 0
        while (row < height):
          var col: int32 = 0
          while (col < width):
            pos = (best_y + row) * 64 + best_x + col
            occupancy[pos] = occupancy[pos] + 1
            col = col + 1
          row = row + 1
        digest = mix(digest, winning)
        digest = mix(digest, best_y * 64 + best_x)
      feature = feature + 1
    map_tile = map_tile + 1
  return digest
