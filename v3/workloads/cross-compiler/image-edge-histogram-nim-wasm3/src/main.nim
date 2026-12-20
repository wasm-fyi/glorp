{.push checks: off.}

var pixels: array[12288, int32]
var gradient: array[12288, int32]
var orientation: array[12288, int32]
var histogram: array[192, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Sobel gradients, non-maximum suppression and orientation histograms.

proc absolute(x: int32): int32 =
  if (x < 0):
    return -x
  return x

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 14):
    var i: int32 = 0
    while (i < 12288):
      var x: int32 = i mod 128
      var y: int32 = i div 128
      pixels[i] = (x * x + y * 9 + frame * 21 + (x div 23) * (y div 14) * 71) mod 256
      gradient[i] = 0
      i = i + 1
    i = 0
    while (i < 192):
      histogram[i] = 0
      i = i + 1
    var y: int32 = 1
    while (y < 95):
      var x: int32 = 1
      while (x < 127):
        var p: int32 = y * 128 + x
        var a: int32 = pixels[p - 129]
        var b: int32 = pixels[p - 128]
        var c: int32 = pixels[p - 127]
        var d: int32 = pixels[p - 1]
        var f: int32 = pixels[p + 1]
        var g: int32 = pixels[p + 127]
        var h: int32 = pixels[p + 128]
        var j: int32 = pixels[p + 129]
        var gx: int32 = c + 2 * f + j - a - 2 * d - g
        var gy: int32 = g + 2 * h + j - a - 2 * b - c
        var ax: int32 = absolute(gx)
        var ay: int32 = absolute(gy)
        var dir: int32 = 0
        if (ay * 2 < ax):
          dir = 0
        elif (ax * 2 < ay):
          dir = 1
        elif (gx * gy >= 0):
          dir = 2
        else:
          dir = 3
        orientation[p] = dir
        gradient[p] = ax + ay
        x = x + 1
      y = y + 1
    y = 1
    while (y < 95):
      var x: int32 = 1
      while (x < 127):
        var p: int32 = y * 128 + x
        var dir: int32 = orientation[p]
        var offset: int32 = 1
        if (dir == 1):
          offset = 128
        elif (dir == 2):
          offset = 129
        elif (dir == 3):
          offset = 127
        var weight: int32 = gradient[p]
        if (weight > gradient[p - offset] and weight >= gradient[p + offset]):
          var bin: int32 = ((y div 16) * 8 + x div 16) * 4 + dir
          histogram[bin] = histogram[bin] + weight
        x = x + 1
      y = y + 1
    i = 0
    while (i < 192):
      digest = mix(digest, histogram[i])
      i = i + 1
    frame = frame + 1
  return digest
