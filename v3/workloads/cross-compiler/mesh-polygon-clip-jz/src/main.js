function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
const x_points = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const y_points = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const next_x = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const next_y = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)

function __workloadChecksum() {
  let digest = 17
  let tile = 0
  while (tile < 28) {
    let triangle = 0
    while (triangle < 576) {
      let i = 0
      while (i < 3) {
        x_points[i] = (triangle * 173 + quot(triangle, 17) * i * 31 + tile * 13 + i * 137) % 384
        y_points[i] = (triangle * 131 + quot(triangle, 19) * i * 17 + tile * 43 + i * 163) % 384
        i = i + 1
      }
      let count = 3
      let boundary = 0
      while (boundary < 4 && count > 0) {
        let clips = 0
        let axis = boundary % 2
        let cutoff = 64
        let direction = 1
        if (boundary > 1) {
          cutoff = 320
          direction = -1
        }
        i = 0
        while (i < count) {
          let prior = (i + count - 1) % count
          let a = x_points[prior]
          let b = x_points[i]
          let av = y_points[prior]
          let bv = y_points[i]
          if (axis == 1) {
            a = y_points[prior]
            b = y_points[i]
            av = x_points[prior]
            bv = x_points[i]
          }
          let low = (a - cutoff) * direction
          let high = (b - cutoff) * direction
          if ((low < 0 && high >= 0) || (low >= 0 && high < 0)) {
            let other = av + quot((bv - av) * (cutoff - a), b - a)
            if (axis == 0) {
              next_x[clips] = cutoff
              next_y[clips] = other
            } else {
              next_x[clips] = other
              next_y[clips] = cutoff
            }
            clips = clips + 1
          }
          if (high >= 0) {
            next_x[clips] = x_points[i]
            next_y[clips] = y_points[i]
            clips = clips + 1
          }
          i = i + 1
        }
        i = 0
        while (i < clips) {
          x_points[i] = next_x[i]
          y_points[i] = next_y[i]
          i = i + 1
        }
        count = clips
        boundary = boundary + 1
      }
      let signed_area = 0
      i = 0
      while (i < count) {
        let next_point = (i + 1) % count
        signed_area = signed_area + x_points[i] * y_points[next_point] - x_points[next_point] * y_points[i]
        i = i + 1
      }
      if (signed_area < 0) {
        signed_area = 0 - signed_area
      }
      digest = mix(digest, count)
      digest = mix(digest, signed_area)
      triangle = triangle + 1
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
