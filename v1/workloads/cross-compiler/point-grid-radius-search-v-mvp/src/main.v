module main

__global (
    buckets []int
    next_point []int
    point_x []int
    point_y []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
@[export: 'benchmark']
fn benchmark() int {
    if buckets.len == 0 {
        buckets = []int{len: 256, init: 0}
    }
    if next_point.len == 0 {
        next_point = []int{len: 2049, init: 0}
    }
    if point_x.len == 0 {
        point_x = []int{len: 2049, init: 0}
    }
    if point_y.len == 0 {
        point_y = []int{len: 2049, init: 0}
    }
  mut digest := 17
  mut survey := 0
  for survey < 28 {
    mut slot := 0
    for slot < 256 {
      buckets[slot] = 0
      slot = slot + 1
    }
    mut entity_id := 1
    for entity_id <= 2048 {
      mut x := (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024
      mut y := (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024
      slot = (y / 64) * 16 + x / 64
      point_x[entity_id] = x
      point_y[entity_id] = y
      next_point[entity_id] = buckets[slot]
      buckets[slot] = entity_id
      entity_id = entity_id + 1
    }
    mut request := 0
    for request < 160 {
      mut x := (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024
      mut y := (request * 193 + (request / 17) * 47 + survey * 53) % 1024
      mut radius := 14 + (request * 13 + survey * 17) % 119
      mut cutoff := radius * radius
      mut closest := cutoff + 1
      mut count := 0
      mut low_y := 0
      mut high_y := 15
      mut low_x := 0
      mut high_x := 15
      if x >= radius {
        low_x = (x - radius) / 64
      }
      if y >= radius {
        low_y = (y - radius) / 64
      }
      if x + radius < 1024 {
        high_x = (x + radius) / 64
      }
      if y + radius < 1024 {
        high_y = (y + radius) / 64
      }
      mut box_y := low_y
      for box_y <= high_y {
        mut box_x := low_x
        for box_x <= high_x {
          entity_id = buckets[16 * box_y + box_x]
          for entity_id > 0 {
            mut dx := x - point_x[entity_id]
            mut dy := y - point_y[entity_id]
            mut distance := dx * dx + dy * dy
            if distance <= cutoff {
              count = count + 1
              if distance < closest {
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
