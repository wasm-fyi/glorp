{.push checks: off.}

var image: array[4096, int32]
var lifting: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var tile: int32 = 0
  while (tile < 28):
    var pos: int32 = 0
    while (pos < 4096):
      var y: int32 = pos div 64
      var x: int32 = pos mod 64
      image[pos] = (x * 13 + y * 17 + (x div 9) * (y div 13) * 71 + tile * 19) mod 257 + (x * y * 31 + tile) mod 23
      pos = pos + 1
    var span: int32 = 64
    while (span > 8):
      var axis: int32 = 0
      while (axis < 2):
        var scan: int32 = 0
        while (scan < span):
          var starting: int32 = scan * 64
          var stride: int32 = 1
          if (axis == 1):
            starting = scan
            stride = 64
          var pair: int32 = 0
          var half: int32 = span div 2
          while (pair < half):
            var p: int32 = starting + pair * 2 * stride
            var a: int32 = image[p]
            var d: int32 = image[p + stride] - a
            lifting[pair] = a + d div 2
            lifting[pair + half] = d
            pair = pair + 1
          var pixel: int32 = 0
          while (pixel < span):
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          scan = scan + 1
        axis = axis + 1
      span = span div 2
    pos = 0
    while (pos < 4096):
      if (pos div 64 >= 8 or pos mod 64 >= 8):
        var detail: int32 = image[pos]
        if (detail > -13 and detail < 13):
          image[pos] = 0
      pos = pos + 1
    span = 16
    while (span <= 64):
      var axis: int32 = 0
      while (axis < 2):
        var scan: int32 = 0
        while (scan < span):
          var starting: int32 = scan
          var stride: int32 = 64
          if (axis == 1):
            starting = scan * 64
            stride = 1
          var pair: int32 = 0
          var half: int32 = span div 2
          while (pair < half):
            var avg: int32 = image[starting + pair * stride]
            var d: int32 = image[starting + (pair + half) * stride]
            var a: int32 = avg - d div 2
            lifting[2 * pair] = a
            lifting[2 * pair + 1] = a + d
            pair = pair + 1
          var pixel: int32 = 0
          while (pixel < span):
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          scan = scan + 1
        axis = axis + 1
      span = span * 2
    pos = 0
    while (pos < 4096):
      digest = mix(digest, image[pos] + 1024)
      pos = pos + 1
    tile = tile + 1
  return digest
