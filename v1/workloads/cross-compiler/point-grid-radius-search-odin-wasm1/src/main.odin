package main

buckets: [256]i32
next_point: [2049]i32
point_x: [2049]i32
point_y: [2049]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  survey: i32 = 0
  for (survey < 28) {
    slot: i32 = 0
    for (slot < 256) {
      buckets[slot] = 0
      slot = slot + 1
    }
    entity_id: i32 = 1
    for (entity_id <= 2048) {
      x: i32 = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024
      y: i32 = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024
      slot = (y / 64) * 16 + x / 64
      point_x[entity_id] = x
      point_y[entity_id] = y
      next_point[entity_id] = buckets[slot]
      buckets[slot] = entity_id
      entity_id = entity_id + 1
    }
    request: i32 = 0
    for (request < 160) {
      x: i32 = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024
      y: i32 = (request * 193 + (request / 17) * 47 + survey * 53) % 1024
      radius: i32 = 14 + (request * 13 + survey * 17) % 119
      cutoff: i32 = radius * radius
      closest: i32 = cutoff + 1
      count: i32 = 0
      low_y: i32 = 0
      high_y: i32 = 15
      low_x: i32 = 0
      high_x: i32 = 15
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
      box_y: i32 = low_y
      for (box_y <= high_y) {
        box_x: i32 = low_x
        for (box_x <= high_x) {
          entity_id = buckets[16 * box_y + box_x]
          for (entity_id > 0) {
            dx: i32 = x - point_x[entity_id]
            dy: i32 = y - point_y[entity_id]
            distance: i32 = dx * dx + dy * dy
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
