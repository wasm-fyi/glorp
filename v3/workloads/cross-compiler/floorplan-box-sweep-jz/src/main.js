function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Counts intersecting service zones in building plans with bucketed start events and an active box set.
const head_at = new Int32Array(new ArrayBuffer(4 * 256), 0, 256)
const next_box = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const right_edge = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const top_edge = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const bottom_edge = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const active_box = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)

function __workloadChecksum() {
  let digest = 17
  let floor_id = 0
  while (floor_id < 24) {
    let x = 0
    while (x < 256) {
      head_at[x] = 0
      x = x + 1
    }
    let box = 1
    while (box <= 1024) {
      x = (box * 37 + floor_id * 43 + quot(box, 13) * 17) % 256
      let y = (box * 79 + floor_id * 11 + (box % 17) * 7) % 512
      right_edge[box] = x + 2 + (box * 13 + floor_id) % 35
      bottom_edge[box] = y
      top_edge[box] = y + 2 + (box * 11 + floor_id * 17) % 50
      next_box[box] = head_at[x]
      head_at[x] = box
      box = box + 1
    }
    let active_count = 0
    x = 0
    while (x < 256) {
      let old = 0
      let kept = 0
      while (old < active_count) {
        box = active_box[old]
        if (right_edge[box] > x) {
          active_box[kept] = box
          kept = kept + 1
        }
        old = old + 1
      }
      active_count = kept
      box = head_at[x]
      while (box > 0) {
        let overlaps = 0
        let covered = 0
        let i = 0
        while (i < active_count) {
          let other = active_box[i]
          let y_lo = bottom_edge[box]
          let y_hi = top_edge[box]
          if (bottom_edge[other] > y_lo) {
            y_lo = bottom_edge[other]
          }
          if (top_edge[other] < y_hi) {
            y_hi = top_edge[other]
          }
          if (y_lo < y_hi) {
            overlaps = overlaps + 1
            let right = right_edge[box]
            if (right_edge[other] < right) {
              right = right_edge[other]
            }
            covered = covered + (right - x) * (y_hi - y_lo)
          }
          i = i + 1
        }
        digest = mix(digest, overlaps)
        digest = mix(digest, covered)
        active_box[active_count] = box
        active_count = active_count + 1
        box = next_box[box]
      }
      x = x + 1
    }
    floor_id = floor_id + 1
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
