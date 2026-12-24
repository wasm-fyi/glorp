function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
const coverage_mask = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const pending_mask = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 25) {
    let pixel = 0
    while (pixel < 4096) {
      let x = pixel % 64
      let y = quot(pixel, 64)
      let footprint = (quot(x, 9) * quot(y, 7) + frame * quot(y, 11) + x * 3 + y * 5) % 47
      let assigned = 0
      if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
        assigned = 1
      }
      if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
        assigned = 1 - assigned
      }
      coverage_mask[pixel] = assigned
      pixel = pixel + 1
    }
    let phase = 0
    while (phase < 4) {
      pixel = 0
      while (pixel < 4096) {
        let count = coverage_mask[pixel]
        if (pixel % 64 > 0) {
          count = count + coverage_mask[pixel - 1]
        }
        if (pixel % 64 < 63) {
          count = count + coverage_mask[pixel + 1]
        }
        if (pixel >= 64) {
          count = count + coverage_mask[pixel - 64]
        }
        if (pixel < 4032) {
          count = count + coverage_mask[pixel + 64]
        }
        let assigned = 0
        if (phase == 0 || phase == 3) {
          if (count == 5) {
            assigned = 1
          }
        } else {
          if (count > 0) {
            assigned = 1
          }
        }
        pending_mask[pixel] = assigned
        pixel = pixel + 1
      }
      pixel = 0
      while (pixel < 4096) {
        coverage_mask[pixel] = pending_mask[pixel]
        pixel = pixel + 1
      }
      phase = phase + 1
    }
    let y = 0
    while (y < 64) {
      let x = 0
      let runs = 0
      let prev = 0
      let pixels = 0
      while (x < 64) {
        let value = coverage_mask[y * 64 + x]
        if (value > prev) {
          runs = runs + 1
        }
        pixels = pixels + value
        prev = value
        x = x + 1
      }
      digest = mix(digest, 65 * runs + pixels)
      y = y + 1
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
