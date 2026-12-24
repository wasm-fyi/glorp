function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
const floor_tree = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const ceil_tree = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)

function __workloadChecksum() {
  let digest = 17
  let station = 0
  while (station < 28) {
    let pos = 0
    while (pos < 2048) {
      let value = (pos * 113 + quot(pos, 31) * 73 + station * 19) % 2048
      floor_tree[pos + 2048] = value
      ceil_tree[pos + 2048] = value
      pos = pos + 1
    }
    pos = 2047
    while (pos > 0) {
      let lo = floor_tree[2 * pos]
      let hi = ceil_tree[2 * pos]
      if (floor_tree[2 * pos + 1] < lo) {
        lo = floor_tree[2 * pos + 1]
      }
      if (ceil_tree[2 * pos + 1] > hi) {
        hi = ceil_tree[2 * pos + 1]
      }
      floor_tree[pos] = lo
      ceil_tree[pos] = hi
      pos = pos - 1
    }
    let operation = 0
    while (operation < 4096) {
      if (operation % 3 == 0) {
        pos = 2048 + (operation * 73 + station * 19) % 2048
        let value = (operation * 29 + station * 131 + quot(operation, 13) * 337) % 2048
        floor_tree[pos] = value
        ceil_tree[pos] = value
        pos = quot(pos, 2)
        while (pos > 0) {
          let lo = floor_tree[2 * pos]
          let hi = ceil_tree[2 * pos]
          if (floor_tree[2 * pos + 1] < lo) {
            lo = floor_tree[2 * pos + 1]
          }
          if (ceil_tree[2 * pos + 1] > hi) {
            hi = ceil_tree[2 * pos + 1]
          }
          floor_tree[pos] = lo
          ceil_tree[pos] = hi
          pos = quot(pos, 2)
        }
      } else {
        let left = (operation * 79 + station * 89 + quot(operation, 17) * 189) % 1976
        let right = left + 2 + (operation * 13 + station * 17) % 71
        left = left + 2048
        right = right + 2048
        let low = 2048
        let high = 0
        while (left < right) {
          if (left % 2 == 1) {
            if (floor_tree[left] < low) {
              low = floor_tree[left]
            }
            if (ceil_tree[left] > high) {
              high = ceil_tree[left]
            }
            left = left + 1
          }
          if (right % 2 == 1) {
            right = right - 1
            if (floor_tree[right] < low) {
              low = floor_tree[right]
            }
            if (ceil_tree[right] > high) {
              high = ceil_tree[right]
            }
          }
          left = quot(left, 2)
          right = quot(right, 2)
        }
        digest = mix(digest, high)
        digest = mix(digest, low)
      }
      operation = operation + 1
    }
    station = station + 1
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
