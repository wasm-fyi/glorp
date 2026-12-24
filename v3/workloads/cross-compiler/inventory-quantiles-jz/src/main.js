function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
const bin_counts = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const inventory = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)

function __workloadChecksum() {
  let digest = 17
  let region = 0
  while (region < 14) {
    let pos = 0
    while (pos < 1025) {
      bin_counts[pos] = 0
      pos = pos + 1
    }
    let item = 0
    while (item < 3072) {
      let price = 1 + (item * 23 + quot(item, 11) * 69 + region * 7) % 1024
      inventory[item] = price
      pos = price
      while (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] + 1
        let step = 1
        while (quot(pos, step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      item = item + 1
    }
    let order = 0
    while (order < 3072) {
      item = (order * 19 + region * 7) % 3072
      let old_price = inventory[item]
      let new_price = 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024
      inventory[item] = new_price
      pos = old_price
      while (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] - 1
        let step = 1
        while (quot(pos, step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      pos = new_price
      while (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] + 1
        let step = 1
        while (quot(pos, step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      if (order % 13 == 0) {
        let target = 1 + (order * 179 + region * 7) % 3072
        let jump = 1024
        pos = 0
        while (jump > 0) {
          let candidate = pos + jump
          if (candidate <= 1024) {
            if (bin_counts[candidate] < target) {
              target = target - bin_counts[candidate]
              pos = candidate
            }
          }
          jump = quot(jump, 2)
        }
        digest = mix(digest, pos + 1)
      }
      order = order + 1
    }
    region = region + 1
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
