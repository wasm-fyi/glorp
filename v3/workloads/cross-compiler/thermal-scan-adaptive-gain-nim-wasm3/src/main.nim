{.push checks: off.}

var band_exposure: array[16, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 32):
    var band: int32 = 0
    while (band < 16):
      band_exposure[band] = 0
      band = band + 1
    var sample: int32 = 0
    while (sample < 16384):
      var x: int32 = sample mod 128
      var y: int32 = sample div 128
      var raw_peak: int32 = (73 * x + 47 * y + 17 * frame + x * y * 3) mod 4096
      var dark: int32 = 80 + (11 * x + 5 * frame) mod 240
      var gain: int32 = 4 + (x div 8 + frame) mod 7
      var corrected: int32 = raw_peak - dark
      if (corrected < 0):
        corrected = 0
      if ((29 * x + 17 * y + 7 * frame) mod 119 < 21):
        corrected = corrected div 4 + 704
      else:
        corrected = corrected * gain div 8
      if (corrected > 4095):
        corrected = 4095
      band = x div 8
      band_exposure[band] = band_exposure[band] + corrected
      sample = sample + 1
    band = 0
    while (band < 16):
      digest = mix(digest, band_exposure[band])
      band = band + 1
    frame = frame + 1
  return digest
