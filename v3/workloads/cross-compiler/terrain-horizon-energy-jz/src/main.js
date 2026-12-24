function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
const ground = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const exposed = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)

function __workloadChecksum() {
  let digest = 17
  let latitude = 0
  while (latitude < 24) {
    let pos = 0
    while (pos < 3072) {
      let x = pos % 64
      let y = quot(pos, 64)
      ground[pos] = 45 + (quot(x, 5) * quot(y, 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57
      exposed[pos] = 0
      pos = pos + 1
    }
    let direction = 0
    while (direction < 4) {
      let slope = 3 + (direction * 13 + latitude * 19) % 27
      let lines = 48
      let steps = 64
      if (direction > 1) {
        lines = 64
        steps = 48
      }
      let line_id = 0
      while (line_id < lines) {
        let step_id = 0
        let skyline = 0
        while (step_id < steps) {
          pos = line_id * 64 + step_id
          if (direction == 1) {
            pos = line_id * 64 + 63 - step_id
          } else if (direction == 2) {
            pos = 64 * step_id + line_id
          } else if (direction == 3) {
            pos = 64 * (47 - step_id) + line_id
          }
          let projection = ground[pos] * 16 + slope * step_id
          if (projection >= skyline) {
            exposed[pos] = exposed[pos] + 20 + slope
            skyline = projection
          }
          step_id = step_id + 1
        }
        line_id = line_id + 1
      }
      direction = direction + 1
    }
    pos = 0
    while (pos < 3072) {
      digest = mix(digest, exposed[pos])
      pos = pos + 1
    }
    latitude = latitude + 1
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
