function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
const coordinates_x = new Int32Array(new ArrayBuffer(4 * 88), 0, 88)
const coordinates_y = new Int32Array(new ArrayBuffer(4 * 88), 0, 88)
const distance_map = new Int32Array(new ArrayBuffer(4 * 7744), 0, 7744)
const order_ids = new Int32Array(new ArrayBuffer(4 * 88), 0, 88)
const picked = new Int32Array(new ArrayBuffer(4 * 88), 0, 88)

function __workloadChecksum() {
  let digest = 17
  let wave = 0
  while (wave < 18) {
    let item = 0
    while (item < 88) {
      coordinates_x[item] = (item * 31 + quot(item, 9) * 71 + wave * 17) % 171
      coordinates_y[item] = (item * 19 + quot(item, 11) * 97 + wave * 31) % 147
      picked[item] = 0
      item = item + 1
    }
    item = 0
    while (item < 88) {
      let other = 0
      while (other < 88) {
        let dx = coordinates_x[item] - coordinates_x[other]
        let dy = coordinates_y[item] - coordinates_y[other]
        if (dx < 0) {
          dx = 0 - dx
        }
        if (dy < 0) {
          dy = 0 - dy
        }
        distance_map[item * 88 + other] = dx + dy
        other = other + 1
      }
      item = item + 1
    }
    let current = 0
    order_ids[0] = current
    picked[current] = 1
    let pos = 1
    while (pos < 88) {
      let selected = 0
      let best = 1000
      item = 0
      while (item < 88) {
        let distance = distance_map[current * 88 + item]
        if (picked[item] == 0 && distance < best) {
          selected = item
          best = distance
        }
        item = item + 1
      }
      order_ids[pos] = selected
      picked[selected] = 1
      current = selected
      pos = pos + 1
    }
    let iteration = 0
    let improving = 1
    while (iteration < 64 && improving > 0) {
      improving = 0
      let left = 0
      while (left < 86 && improving == 0) {
        let a = order_ids[left]
        let b = order_ids[left + 1]
        let right = left + 2
        while (right < 88 && improving == 0) {
          let c = order_ids[right]
          let d = order_ids[(right + 1) % 88]
          let old_cost = distance_map[a * 88 + b] + distance_map[c * 88 + d]
          let new_cost = distance_map[a * 88 + c] + distance_map[b * 88 + d]
          if (new_cost < old_cost) {
            let lo = left + 1
            let hi = right
            while (lo < hi) {
              let swap = order_ids[lo]
              order_ids[lo] = order_ids[hi]
              order_ids[hi] = swap
              lo = lo + 1
              hi = hi - 1
            }
            improving = 1
          }
          right = right + 1
        }
        left = left + 1
      }
      iteration = iteration + 1
    }
    pos = 0
    let total = 0
    while (pos < 88) {
      let a = order_ids[pos]
      let b = order_ids[(pos + 1) % 88]
      total = total + distance_map[a * 88 + b]
      digest = mix(digest, a)
      pos = pos + 1
    }
    digest = mix(digest, total)
    wave = wave + 1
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
