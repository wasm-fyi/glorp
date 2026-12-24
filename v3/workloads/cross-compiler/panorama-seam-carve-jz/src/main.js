// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
const pixels = new Int32Array(5120)
const costs = new Int32Array(5120)
const parents = new Int32Array(5120)
const seam = new Int32Array(64)

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 8) {
    let y = 0
    while (y < 64) {
      let x = 0
      while (x < 80) {
        pixels[y * 80 + x] = (x * x + y * 31 + x * y * 3 + (Math.trunc(x/11)) * (Math.trunc(y/9)) * 17 + frame * (101 + x)) % 256
        x = x + 1
      }
      y = y + 1
    }
    let width = 80
    while (width > 74) {
      y = 0
      while (y < 64) {
        let x = 0
        while (x < width) {
          let p = y * 80 + x
          let l = p
          let r = p
          let u = p
          let d = p
          if (x > 0) {
            l = p - 1
          }
          if (x + 1 < width) {
            r = p + 1
          }
          if (y > 0) {
            u = p - 80
          }
          if (y < 63) {
            d = p + 80
          }
          let gx = pixels[r] - pixels[l]
          let gy = pixels[d] - pixels[u]
          let energy = gx * gx + gy * gy
          let parent = x
          if (y > 0) {
            if (x > 0) {
              parent = x - 1
            }
            if (costs[u] < costs[y * 80 - 80 + parent]) {
              parent = x
            }
            if (x + 1 < width) {
              if (costs[u + 1] < costs[y * 80 - 80 + parent]) {
                parent = x + 1
              }
            }
            energy = energy + costs[y * 80 - 80 + parent]
          }
          costs[p] = energy
          parents[p] = parent
          x = x + 1
        }
        y = y + 1
      }
      let best = 0
      let candidate = 1
      while (candidate < width) {
        if (costs[5040 + candidate] < costs[5040 + best]) {
          best = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, costs[5040 + best] % 16777213)
      y = 64
      while (y > 0) {
        y = y - 1
        seam[y] = best
        best = parents[y * 80 + best]
      }
      y = 0
      while (y < 64) {
        let x = seam[y]
        digest = mix(digest, x)
        while (x + 1 < width) {
          pixels[y * 80 + x] = pixels[y * 80 + x + 1]
          x = x + 1
        }
        y = y + 1
      }
      width = width - 1
    }
    y = 0
    while (y < 64) {
      let x = 0
      while (x < width) {
        digest = mix(digest, pixels[y * 80 + x])
        x = x + 1
      }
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
