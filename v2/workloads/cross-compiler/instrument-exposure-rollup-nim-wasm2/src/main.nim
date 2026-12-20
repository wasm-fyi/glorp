{.push checks: off.}

var luminance: array[20480, int32]
var usable: array[20480, int32]
var tile_exposure: array[80, int32]
var tile_saturation: array[80, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 18):
    zeroMem(addr tile_exposure[0], sizeof(tile_exposure))
    zeroMem(addr tile_saturation[0], sizeof(tile_saturation))
    var i: int32 = 0
    while (i < 20480):
      var x: int32 = i mod 160
      var y: int32 = i div 160
      luminance[i] = (x * 31 + y * 19 + x * y * 13 + (x div 17) * frame * 47) mod 1024
      var mask_value: int32 = 1
      if ((x * 11 + y * 17 + frame * 31) mod 73 < 7):
        mask_value = 0
      usable[i] = mask_value
      i = i + 1
    i = 0
    i = 0
    while (i < 20480):
      var x: int32 = i mod 160
      var y: int32 = i div 160
      var tile: int32 = (x div 16) + 10 * (y div 16)
      var reading: int32 = luminance[i]
      tile_exposure[tile] = tile_exposure[tile] + reading * usable[i]
      if (reading >= 984 and usable[i] > 0):
        tile_saturation[tile] = tile_saturation[tile] + 1
      i = i + 1
    i = 0
    while (i < 80):
      digest = mix(digest, tile_exposure[i])
      digest = mix(digest, tile_saturation[i])
      i = i + 1
    frame = frame + 1
  return digest
