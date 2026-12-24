function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
const min_x = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const max_x = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const min_y = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const max_y = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const pending = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)

function __workloadChecksum() {
  let digest = 17
  let scene = 0
  while (scene < 26) {
    let item = 0
    while (item < 256) {
      let sector_x = quot(item, 16) % 4
      let sector_y = quot(item, 64) % 4
      let x = sector_x * 128 + (item * 97 + scene * 71) % 113
      let y = sector_y * 128 + (item * 71 + scene * 97) % 113
      min_x[256 + item] = x
      min_y[256 + item] = y
      max_x[256 + item] = x + 4 + (item * 43 + scene * 17) % 29
      max_y[256 + item] = y + 4 + (item * 37 + scene * 23) % 25
      item = item + 1
    }
    let node_id = 255
    while (node_id > 0) {
      let left = 2 * node_id
      let right = left + 1
      min_x[node_id] = min_x[left]
      min_y[node_id] = min_y[left]
      max_x[node_id] = max_x[left]
      max_y[node_id] = max_y[left]
      if (min_x[right] < min_x[node_id]) {
        min_x[node_id] = min_x[right]
      }
      if (min_y[right] < min_y[node_id]) {
        min_y[node_id] = min_y[right]
      }
      if (max_x[right] > max_x[node_id]) {
        max_x[node_id] = max_x[right]
      }
      if (max_y[right] > max_y[node_id]) {
        max_y[node_id] = max_y[right]
      }
      node_id = node_id - 1
    }
    let ray_id = 0
    while (ray_id < 320) {
      let x = (ray_id * 29 + scene * 47) % 99
      let y = (ray_id * 31 + scene * 67 + quot(ray_id, 17) * 13) % 512
      let slope = (ray_id * 53 + scene * 23) % 145 - 72
      let hits = 0
      let hit_ids = 0
      pending[0] = 1
      let depth = 1
      while (depth > 0) {
        depth = depth - 1
        node_id = pending[depth]
        let start_x = min_x[node_id]
        let stop_x = max_x[node_id]
        if (x > start_x) {
          start_x = x
        }
        if (start_x <= stop_x) {
          let at_start = 64 * y + slope * (start_x - x)
          let at_stop = 64 * y + slope * (stop_x - x)
          let bottom = at_start
          let top = at_stop
          if (at_start > at_stop) {
            bottom = at_stop
            top = at_start
          }
          if (top >= 64 * min_y[node_id] && bottom <= 64 * max_y[node_id]) {
            if (node_id >= 256) {
              hits = hits + 1
              hit_ids = hit_ids + node_id - 255
            } else {
              pending[depth] = 2 * node_id + 1
              pending[depth + 1] = 2 * node_id
              depth = depth + 2
            }
          }
        }
      }
      digest = mix(digest, hits)
      digest = mix(digest, hit_ids)
      ray_id = ray_id + 1
    }
    scene = scene + 1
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
