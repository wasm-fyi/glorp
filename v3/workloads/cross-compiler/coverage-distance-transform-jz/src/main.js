function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
const base_map = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const horizontal = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const result_map = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const ridge = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const boundary = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)

function __workloadChecksum() {
  let digest = 17
  let district = 0
  while (district < 22) {
    let x = 0
    while (x < 3072) {
      base_map[x] = 16384
      if ((x * 97 + quot(x, 29) * 43 + 17 * district) % 199 < 4) {
        base_map[x] = 0
      }
      x = x + 1
    }
    let axis = 0
    while (axis < 2) {
      let lines = 48
      let span = 64
      let stride = 1
      if (axis == 1) {
        lines = 64
        span = 48
        stride = 64
      }
      let line_id = 0
      while (line_id < lines) {
        let origin = line_id * 64
        if (axis == 1) {
          origin = line_id
        }
        let size = 1
        ridge[0] = 0
        boundary[0] = -16384
        let pos = 1
        while (pos < span) {
          let p = origin + pos * stride
          let current = base_map[p]
          if (axis == 1) {
            current = horizontal[p]
          }
          let start_at = 0
          let searching = 1
          while (searching > 0) {
            let prior = ridge[size - 1]
            let q = origin + prior * stride
            let previous = base_map[q]
            if (axis == 1) {
              previous = horizontal[q]
            }
            let numerator = current + pos * pos - previous - prior * prior
            let denominator = 2 * (pos - prior)
            start_at = quot(numerator, denominator)
            if (numerator > 0 && numerator % denominator > 0) {
              start_at = start_at + 1
            }
            if (start_at > boundary[size - 1]) {
              searching = 0
            } else {
              size = size - 1
            }
          }
          ridge[size] = pos
          boundary[size] = start_at
          size = size + 1
          pos = pos + 1
        }
        let v = 0
        pos = 0
        while (pos < span) {
          let next_id = v + 1
          let choosing = 1
          while (next_id < size && choosing > 0) {
            if (boundary[next_id] <= pos) {
              v = next_id
              next_id = next_id + 1
            } else {
              choosing = 0
            }
          }
          let source_id = ridge[v]
          let delta = pos - source_id
          let q = origin + source_id * stride
          let p = origin + pos * stride
          if (axis == 0) {
            horizontal[p] = base_map[q] + delta * delta
          } else {
            result_map[p] = horizontal[q] + delta * delta
          }
          pos = pos + 1
        }
        line_id = line_id + 1
      }
      axis = axis + 1
    }
    x = 0
    while (x < 3072) {
      digest = mix(digest, result_map[x])
      x = x + 1
    }
    district = district + 1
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
