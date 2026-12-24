function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
const x_values = new Int32Array(new ArrayBuffer(4 * 768), 0, 768)
const y_values = new Int32Array(new ArrayBuffer(4 * 768), 0, 768)
const bucket_head = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const bucket_next = new Int32Array(new ArrayBuffer(4 * 769), 0, 769)
const hull_stack = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)

function __workloadChecksum() {
  let digest = 17
  let parcel = 0
  while (parcel < 26) {
    let x = 0
    while (x < 1024) {
      bucket_head[x] = 0
      x = x + 1
    }
    let point = 1
    while (point <= 768) {
      x = (point * 89 + parcel * 31) % 1024
      bucket_next[point] = bucket_head[x]
      bucket_head[x] = point
      point = point + 1
    }
    x = 0
    point = 0
    while (x < 1024) {
      let candidate = bucket_head[x]
      if (candidate > 0) {
        x_values[point] = x
        y_values[point] = (candidate * 83 + quot(candidate, 17) * 59 + parcel * 23) % 1024
        point = point + 1
      }
      x = x + 1
    }
    let used = 0
    let pass_id = 0
    while (pass_id < 2) {
      let c = 0
      let threshold = used
      while (c < point) {
        let i = c
        if (pass_id > 0) {
          i = point - c - 1
        }
        let dropping = 1
        while (used >= threshold + 2 && dropping > 0) {
          let a = hull_stack[used - 2]
          let b = hull_stack[used - 1]
          let turn = (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a])
          if (turn <= 0) {
            used = used - 1
          } else {
            dropping = 0
          }
        }
        hull_stack[used] = i
        used = used + 1
        c = c + 1
      }
      used = used - 1
      pass_id = pass_id + 1
    }
    let i = 0
    let area2 = 0
    while (i < used) {
      let current = hull_stack[i]
      let successor = hull_stack[(i + 1) % used]
      area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor]
      i = i + 1
    }
    digest = mix(digest, used)
    digest = mix(digest, area2)
    parcel = parcel + 1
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
