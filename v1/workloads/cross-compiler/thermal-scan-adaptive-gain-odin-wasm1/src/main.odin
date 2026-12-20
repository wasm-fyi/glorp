package main

band_exposure: [16]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 32) {
    band: i32 = 0
    for (band < 16) {
      band_exposure[band] = 0
      band = band + 1
    }
    sample: i32 = 0
    for (sample < 16384) {
      x: i32 = sample % 128
      y: i32 = sample / 128
      raw_peak: i32 = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096
      dark: i32 = 80 + (11 * x + 5 * frame) % 240
      gain: i32 = 4 + (x / 8 + frame) % 7
      corrected: i32 = raw_peak - dark
      if (corrected < 0) {
        corrected = 0
      }
      if ((29 * x + 17 * y + 7 * frame) % 119 < 21) {
        corrected = corrected / 4 + 704
      } else {
        corrected = corrected * gain / 8
      }
      if (corrected > 4095) {
        corrected = 4095
      }
      band = x / 8
      band_exposure[band] = band_exposure[band] + corrected
      sample = sample + 1
    }
    band = 0
    for (band < 16) {
      digest = mix(digest, band_exposure[band])
      band = band + 1
    }
    frame = frame + 1
  }
  return digest
}
