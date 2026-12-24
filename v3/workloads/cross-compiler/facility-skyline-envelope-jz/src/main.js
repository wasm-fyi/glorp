function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
const head_at = new Int32Array(new ArrayBuffer(4 * 513), 0, 513)
const next_event = new Int32Array(new ArrayBuffer(4 * 1537), 0, 1537)
const height_of = new Int32Array(new ArrayBuffer(4 * 1537), 0, 1537)
const population = new Int32Array(new ArrayBuffer(4 * 257), 0, 257)

function __workloadChecksum() {
  let digest = 17
  let facility = 0
  while (facility < 30) {
    let x = 0
    while (x <= 512) {
      head_at[x] = 0
      x = x + 1
    }
    let elevation = 0
    while (elevation <= 256) {
      population[elevation] = 0
      elevation = elevation + 1
    }
    let item = 0
    while (item < 768) {
      let left = (item * 131 + quot(item, 29) * 17 + facility * 67) % 512
      let right = left + 2 + (item * 17 + facility * 23) % 57
      if (right > 512) {
        right = 512
      }
      elevation = 1 + (item * 31 + quot(item, 17) * 7 + facility * 43) % 256
      let open_edge = item * 2 + 1
      let close_edge = open_edge + 1
      next_event[open_edge] = head_at[left]
      height_of[open_edge] = elevation
      head_at[left] = open_edge
      next_event[close_edge] = head_at[right]
      height_of[close_edge] = elevation
      head_at[right] = close_edge
      item = item + 1
    }
    x = 0
    let peak = 0
    let previous = 0
    let filled_area = 0
    while (x <= 512) {
      let event_id = head_at[x]
      while (event_id > 0) {
        elevation = height_of[event_id]
        if (event_id % 2 == 1) {
          population[elevation] = population[elevation] + 1
          if (elevation > peak) {
            peak = elevation
          }
        } else {
          population[elevation] = population[elevation] - 1
        }
        event_id = next_event[event_id]
      }
      while (peak > 0 && population[peak] == 0) {
        peak = peak - 1
      }
      if (peak != previous) {
        digest = mix(digest, x)
        digest = mix(digest, peak)
        previous = peak
      }
      filled_area = filled_area + peak
      x = x + 1
    }
    digest = mix(digest, filled_area)
    facility = facility + 1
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
