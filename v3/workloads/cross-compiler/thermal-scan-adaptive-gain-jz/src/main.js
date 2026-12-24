function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
const band_exposure = new Int32Array(new ArrayBuffer(4 * 16), 0, 16)

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 32) {
    let band = 0
    while (band < 16) {
      band_exposure[band] = 0
      band = band + 1
    }
    let sample = 0
    while (sample < 16384) {
      let x = sample % 128
      let y = quot(sample, 128)
      let raw_peak = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096
      let dark = 80 + (11 * x + 5 * frame) % 240
      let gain = 4 + (quot(x, 8) + frame) % 7
      let corrected = raw_peak - dark
      if (corrected < 0) {
        corrected = 0
      }
      if ((29 * x + 17 * y + 7 * frame) % 119 < 21) {
        corrected = quot(corrected, 4) + 704
      } else {
        corrected = quot(corrected * gain, 8)
      }
      if (corrected > 4095) {
        corrected = 4095
      }
      band = quot(x, 8)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
