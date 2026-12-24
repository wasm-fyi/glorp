function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
const change_head = new Int32Array(new ArrayBuffer(4 * 257), 0, 257)
const event_next = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const event_lower = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const event_upper = new Int32Array(new ArrayBuffer(4 * 1025), 0, 1025)
const coverage_units = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
const previous_mask = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)

function __workloadChecksum() {
  let digest = 17
  let zone = 0
  while (zone < 30) {
    let x = 0
    while (x <= 256) {
      change_head[x] = 0
      x = x + 1
    }
    let y = 0
    while (y < 192) {
      coverage_units[y] = 0
      previous_mask[y] = 0
      y = y + 1
    }
    let item = 0
    while (item < 512) {
      let left = (item * 73 + quot(item, 17) * 47 + zone * 37) % 256
      let lower = (item * 31 + quot(item, 19) * 13 + zone * 71) % 192
      let right = left + 1 + (item * 19 + zone * 17) % 27
      let upper = lower + 1 + (item * 83 + zone * 41) % 19
      if (right > 256) {
        right = 256
      }
      if (upper > 192) {
        upper = 192
      }
      let opening = item * 2 + 1
      let closing = opening + 1
      event_next[opening] = change_head[left]
      event_lower[opening] = lower
      event_upper[opening] = upper
      change_head[left] = opening
      event_next[closing] = change_head[right]
      event_lower[closing] = lower
      event_upper[closing] = upper
      change_head[right] = closing
      item = item + 1
    }
    let area = 0
    let perimeter = 0
    x = 0
    while (x <= 256) {
      let event_id = change_head[x]
      while (event_id > 0) {
        y = event_lower[event_id]
        let upper = event_upper[event_id]
        let direction = 1
        if (event_id % 2 == 0) {
          direction = -1
        }
        while (y < upper) {
          coverage_units[y] = coverage_units[y] + direction
          y = y + 1
        }
        event_id = event_next[event_id]
      }
      y = 0
      let below = 0
      while (y < 192) {
        let state = 0
        if (coverage_units[y] > 0) {
          state = 1
        }
        if (state != below) {
          perimeter = perimeter + 1
        }
        if (state != previous_mask[y]) {
          perimeter = perimeter + 1
        }
        previous_mask[y] = state
        below = state
        area = area + state
        y = y + 1
      }
      perimeter = perimeter + below
      x = x + 1
    }
    digest = mix(digest, area)
    digest = mix(digest, perimeter)
    zone = zone + 1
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
