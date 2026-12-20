// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
///|
pub fn benchmark() -> Int {
  let buckets : FixedArray[Int] = FixedArray::make(256, 0)
  let next_point : FixedArray[Int] = FixedArray::make(2049, 0)
  let point_x : FixedArray[Int] = FixedArray::make(2049, 0)
  let point_y : FixedArray[Int] = FixedArray::make(2049, 0)
  let mut digest = 17
  let mut survey = 0
  while (survey < 28) {
    let mut slot = 0
    while (slot < 256) {
      buckets[slot] = 0
      slot = slot + 1
    }
    let mut entity_id = 1
    while (entity_id <= 2048) {
      let x = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024
      let y = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024
      slot = (y / 64) * 16 + x / 64
      point_x[entity_id] = x
      point_y[entity_id] = y
      next_point[entity_id] = buckets[slot]
      buckets[slot] = entity_id
      entity_id = entity_id + 1
    }
    let mut request = 0
    while (request < 160) {
      let x = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024
      let y = (request * 193 + (request / 17) * 47 + survey * 53) % 1024
      let radius = 14 + (request * 13 + survey * 17) % 119
      let cutoff = radius * radius
      let mut closest = cutoff + 1
      let mut count = 0
      let mut low_y = 0
      let mut high_y = 15
      let mut low_x = 0
      let mut high_x = 15
      if (x >= radius) {
        low_x = (x - radius) / 64
      }
      if (y >= radius) {
        low_y = (y - radius) / 64
      }
      if (x + radius < 1024) {
        high_x = (x + radius) / 64
      }
      if (y + radius < 1024) {
        high_y = (y + radius) / 64
      }
      let mut box_y = low_y
      while (box_y <= high_y) {
        let mut box_x = low_x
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
