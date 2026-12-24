function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
const image = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const lifting = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)

function __workloadChecksum() {
  let digest = 17
  let tile = 0
  while (tile < 28) {
    let pos = 0
    while (pos < 4096) {
      let y = quot(pos, 64)
      let x = pos % 64
      image[pos] = (x * 13 + y * 17 + quot(x, 9) * quot(y, 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23
      pos = pos + 1
    }
    let span = 64
    while (span > 8) {
      let axis = 0
      while (axis < 2) {
        let scan = 0
        while (scan < span) {
          let starting = scan * 64
          let stride = 1
          if (axis == 1) {
            starting = scan
            stride = 64
          }
          let pair = 0
          let half = quot(span, 2)
          while (pair < half) {
            let p = starting + pair * 2 * stride
            let a = image[p]
            let d = image[p + stride] - a
            lifting[pair] = a + quot(d, 2)
            lifting[pair + half] = d
            pair = pair + 1
          }
          let pixel = 0
          while (pixel < span) {
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          }
          scan = scan + 1
        }
        axis = axis + 1
      }
      span = quot(span, 2)
    }
    pos = 0
    while (pos < 4096) {
      if (quot(pos, 64) >= 8 || pos % 64 >= 8) {
        let detail = image[pos]
        if (detail > -13 && detail < 13) {
          image[pos] = 0
        }
      }
      pos = pos + 1
    }
    span = 16
    while (span <= 64) {
      let axis = 0
      while (axis < 2) {
        let scan = 0
        while (scan < span) {
          let starting = scan
          let stride = 64
          if (axis == 1) {
            starting = scan * 64
            stride = 1
          }
          let pair = 0
          let half = quot(span, 2)
          while (pair < half) {
            let avg = image[starting + pair * stride]
            let d = image[starting + (pair + half) * stride]
            let a = avg - quot(d, 2)
            lifting[2 * pair] = a
            lifting[2 * pair + 1] = a + d
            pair = pair + 1
          }
          let pixel = 0
          while (pixel < span) {
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          }
          scan = scan + 1
        }
        axis = axis + 1
      }
      span = span * 2
    }
    pos = 0
    while (pos < 4096) {
      digest = mix(digest, image[pos] + 1024)
      pos = pos + 1
    }
    tile = tile + 1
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
