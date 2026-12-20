// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
///|
pub fn benchmark() -> Int {
  let band_exposure : FixedArray[Int] = FixedArray::make(16, 0)
  let mut digest = 17
  let mut frame = 0
  while (frame < 32) {
    let mut band = 0
    while (band < 16) {
      band_exposure[band] = 0
      band = band + 1
    }
    let mut sample = 0
    while (sample < 16384) {
      let x = sample % 128
      let y = sample / 128
      let raw_peak = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096
      let dark = 80 + (11 * x + 5 * frame) % 240
      let gain = 4 + (x / 8 + frame) % 7
      let mut corrected = raw_peak - dark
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
    while (band < 16) {
      digest = mix(digest, band_exposure[band])
      band = band + 1
    }
    frame = frame + 1
  }
  return digest
}
