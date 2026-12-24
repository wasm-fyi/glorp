function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
const delta_x = new Int32Array(new ArrayBuffer(4 * 288), 0, 288)
const delta_y = new Int32Array(new ArrayBuffer(4 * 288), 0, 288)

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 34) {
    let original_x = (frame * 17 + 41) % 73 - 36
    let original_y = (frame * 19 + 71) % 85 - 42
    let i = 0
    while (i < 288) {
      let nx = (i * 37 + frame * 31 + quot(i, 17) * 19) % 11 - 5
      let ny = (i * 47 + frame * 43 + quot(i, 19) * 31) % 13 - 6
      if ((i * 71 + frame * 13) % 97 < 27) {
        nx = (i * 71 + frame * 13) % 119 - 59
        ny = (i * 37 + frame * 73) % 139 - 69
      }
      delta_x[i] = original_x + nx
      delta_y[i] = original_y + ny
      i = i + 1
    }
    let trial = 0
    let inlier_best = 0
    let cost_best = 10000000
    let pick_x = 0
    let pick_y = 0
    while (trial < 80) {
      let candidate = (trial * 71 + frame * 31) % 288
      let x = delta_x[candidate]
      let y = delta_y[candidate]
      let count = 0
      let cost = 0
      i = 0
      while (i < 288) {
        let dx = delta_x[i] - x
        let dy = delta_y[i] - y
        let error_value = dx * dx + dy * dy
        if (error_value <= 113) {
          count = count + 1
          cost = cost + error_value
        }
        i = i + 1
      }
      if (count > inlier_best || (count == inlier_best && cost < cost_best)) {
        inlier_best = count
        cost_best = cost
        pick_x = x
        pick_y = y
      }
      trial = trial + 1
    }
    let sum_x = 0
    let sum_y = 0
    i = 0
    while (i < 288) {
      let x = delta_x[i]
      let y = delta_y[i]
      let dx = x - pick_x
      let dy = y - pick_y
      if (dx * dx + dy * dy <= 113) {
        sum_x = sum_x + x
        sum_y = sum_y + y
      }
      i = i + 1
    }
    let center_x = quot(sum_x, inlier_best)
    let center_y = quot(sum_y, inlier_best)
    digest = mix(digest, center_x + 1024)
    digest = mix(digest, center_y + 1024)
    digest = mix(digest, inlier_best)
    digest = mix(digest, cost_best)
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
