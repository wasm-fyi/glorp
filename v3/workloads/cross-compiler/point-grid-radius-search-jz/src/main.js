function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
const buckets = new Int32Array(new ArrayBuffer(4 * 256), 0, 256)
const next_point = new Int32Array(new ArrayBuffer(4 * 2049), 0, 2049)
const point_x = new Int32Array(new ArrayBuffer(4 * 2049), 0, 2049)
const point_y = new Int32Array(new ArrayBuffer(4 * 2049), 0, 2049)

function __workloadChecksum() {
  let digest = 17
  let survey = 0
  while (survey < 28) {
    let slot = 0
    while (slot < 256) {
      buckets[slot] = 0
      slot = slot + 1
    }
    let entity_id = 1
    while (entity_id <= 2048) {
      let x = (entity_id * 109 + quot(entity_id, 37) * survey * 43 + survey * 71) % 1024
      let y = (entity_id * 157 + quot(entity_id, 19) * 31 + survey * 37) % 1024
      slot = quot(y, 64) * 16 + quot(x, 64)
      point_x[entity_id] = x
      point_y[entity_id] = y
      next_point[entity_id] = buckets[slot]
      buckets[slot] = entity_id
      entity_id = entity_id + 1
    }
    let request = 0
    while (request < 160) {
      let x = (request * 71 + quot(request, 11) * survey * 37 + survey * 17) % 1024
      let y = (request * 193 + quot(request, 17) * 47 + survey * 53) % 1024
      let radius = 14 + (request * 13 + survey * 17) % 119
      let cutoff = radius * radius
      let closest = cutoff + 1
      let count = 0
      let low_y = 0
      let high_y = 15
      let low_x = 0
      let high_x = 15
      if (x >= radius) {
        low_x = quot(x - radius, 64)
      }
      if (y >= radius) {
        low_y = quot(y - radius, 64)
      }
      if (x + radius < 1024) {
        high_x = quot(x + radius, 64)
      }
      if (y + radius < 1024) {
        high_y = quot(y + radius, 64)
      }
      let box_y = low_y
      while (box_y <= high_y) {
        let box_x = low_x
        while (box_x <= high_x) {
          entity_id = buckets[16 * box_y + box_x]
          while (entity_id > 0) {
            let dx = x - point_x[entity_id]
            let dy = y - point_y[entity_id]
            let distance = dx * dx + dy * dy
            if (distance <= cutoff) {
              count = count + 1
              if (distance < closest) {
                closest = distance
              }
            }
            entity_id = next_point[entity_id]
          }
          box_x = box_x + 1
        }
        box_y = box_y + 1
      }
      digest = mix(digest, count)
      digest = mix(digest, closest)
      request = request + 1
    }
    survey = survey + 1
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
