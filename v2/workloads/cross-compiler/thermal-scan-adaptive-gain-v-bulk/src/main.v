module main

__global (
    band_exposure []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
@[export: 'benchmark']
fn benchmark() int {
    if band_exposure.len == 0 {
        band_exposure = []int{len: 16, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 32 {
    mut band := 0
    for band < 16 {
      band_exposure[band] = 0
      band = band + 1
    }
    mut sample := 0
    for sample < 16384 {
      mut x := sample % 128
      mut y := sample / 128
      mut raw_peak := (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096
      mut dark := 80 + (11 * x + 5 * frame) % 240
      mut gain := 4 + (x / 8 + frame) % 7
      mut corrected := raw_peak - dark
      if corrected < 0 {
        corrected = 0
      }
      if (29 * x + 17 * y + 7 * frame) % 119 < 21 {
        corrected = corrected / 4 + 704
      } else {
        corrected = corrected * gain / 8
      }
      if corrected > 4095 {
        corrected = 4095
      }
      band = x / 8
      band_exposure[band] = band_exposure[band] + corrected
      sample = sample + 1
    }
    band = 0
    for band < 16 {
      digest = mix(digest, band_exposure[band])
      band = band + 1
    }
    frame = frame + 1
  }
  return digest
}
