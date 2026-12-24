// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Sobel gradients, non-maximum suppression and orientation histograms.
const pixels = new Int32Array(new ArrayBuffer(4 * 12288), 0, 12288)
const gradient = new Int32Array(new ArrayBuffer(4 * 12288), 0, 12288)
const orientation = new Int32Array(new ArrayBuffer(4 * 12288), 0, 12288)
const histogram = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
function absolute(x) {
  if (x < 0) {
    return -x
  }
  return x
}

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 14) {
    let i = 0
    while (i < 12288) {
      let x = i % 128
      let y = Math.trunc(i/128)
      pixels[i] = (x * x + y * 9 + frame * 21 + (Math.trunc(x/23)) * (Math.trunc(y/14)) * 71) % 256
      gradient[i] = 0
      i = i + 1
    }
    i = 0
    while (i < 192) {
      histogram[i] = 0
      i = i + 1
    }
    let y = 1
    while (y < 95) {
      let x = 1
      while (x < 127) {
        let p = y * 128 + x
        let a = pixels[p - 129]
        let b = pixels[p - 128]
        let c = pixels[p - 127]
        let d = pixels[p - 1]
        let f = pixels[p + 1]
        let g = pixels[p + 127]
        let h = pixels[p + 128]
        let j = pixels[p + 129]
        let gx = c + 2 * f + j - a - 2 * d - g
        let gy = g + 2 * h + j - a - 2 * b - c
        let ax = absolute(gx)
        let ay = absolute(gy)
        let dir = 0
        if (ay * 2 < ax) {
          dir = 0
        } else if (ax * 2 < ay) {
          dir = 1
        } else if (gx * gy >= 0) {
          dir = 2
        } else {
          dir = 3
        }
        orientation[p] = dir
        gradient[p] = ax + ay
        x = x + 1
      }
      y = y + 1
    }
    y = 1
    while (y < 95) {
      let x = 1
      while (x < 127) {
        let p = y * 128 + x
        let dir = orientation[p]
        let offset = 1
        if (dir == 1) {
          offset = 128
        } else if (dir == 2) {
          offset = 129
        } else if (dir == 3) {
          offset = 127
        }
        let weight = gradient[p]
        if (weight > gradient[p - offset] && weight >= gradient[p + offset]) {
          let bin = ((Math.trunc(y/16)) * 8 + Math.trunc(x/16)) * 4 + dir
          histogram[bin] = histogram[bin] + weight
        }
        x = x + 1
      }
      y = y + 1
    }
    i = 0
    while (i < 192) {
      digest = mix(digest, histogram[i])
      i = i + 1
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
