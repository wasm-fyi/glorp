{.push checks: off.}

var texels: array[4096, int32]
var mip_one: array[1024, int32]
var mip_two: array[256, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var mip_case: int32 = 0
  while (mip_case < 28):
    var pos: int32 = 0
    while (pos < 4096):
      var x: int32 = pos mod 64
      var y: int32 = pos div 64
      texels[pos] = (x * 73 + y * 43 + mip_case * 29 + (x div 9) * (y div 5) * 67) mod 256
      pos = pos + 1
    pos = 0
    while (pos < 1024):
      var base: int32 = (pos div 32) * 128 + (pos mod 32) * 2
      mip_one[pos] = (texels[base] + texels[base + 1] + texels[base + 64] + texels[base + 65] + 2) div 4
      pos = pos + 1
    pos = 0
    while (pos < 256):
      var base: int32 = (pos div 16) * 64 + (pos mod 16) * 2
      mip_two[pos] = (mip_one[base] + mip_one[base + 1] + mip_one[base + 32] + mip_one[base + 33] + 2) div 4
      pos = pos + 1
    var sample: int32 = 0
    while (sample < 8192):
      var x_fp: int32 = (sample * (97 + mip_case mod 11) + (sample div 37) * 71 + mip_case * 19) mod 4096
      var y_fp: int32 = (sample * (59 + mip_case mod 17) + (sample div 23) * 131 + mip_case * 37) mod 4096
      var level: int32 = (sample * 13 + mip_case * 7 + (sample div 89) * 31) mod 3
      var band: int32 = 64
      if (level == 1):
        band = 32
      elif (level == 2):
        band = 16
      var scale: int32 = 64 div band
      x_fp = x_fp div scale
      y_fp = y_fp div scale
      var x: int32 = x_fp div 64
      var y: int32 = y_fp div 64
      var xf: int32 = x_fp mod 64
      var yf: int32 = y_fp mod 64
      var r: int32 = (x + 1) mod band
      var b: int32 = (y + 1) mod band
      var a00: int32 = 0
      var a01: int32 = 0
      var a10: int32 = 0
      var a11: int32 = 0
      if (level == 0):
        a00 = texels[y * band + x]
        a01 = texels[y * band + r]
        a10 = texels[b * band + x]
        a11 = texels[b * band + r]
      elif (level == 1):
        a00 = mip_one[y * band + x]
        a01 = mip_one[y * band + r]
        a10 = mip_one[b * band + x]
        a11 = mip_one[b * band + r]
      else:
        a00 = mip_two[y * band + x]
        a01 = mip_two[y * band + r]
        a10 = mip_two[b * band + x]
        a11 = mip_two[b * band + r]
      var top: int32 = a00 * (64 - xf) + a01 * xf
      var bottom: int32 = a10 * (64 - xf) + a11 * xf
      var value: int32 = (top * (64 - yf) + bottom * yf + 2048) div 4096
      digest = mix(digest, value)
      sample = sample + 1
    mip_case = mip_case + 1
  return digest
