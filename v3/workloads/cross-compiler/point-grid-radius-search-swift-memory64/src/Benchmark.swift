private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
private var buckets = InlineArray<256, Int32>(repeating: 0)
private var next_point = InlineArray<2049, Int32>(repeating: 0)
private var point_x = InlineArray<2049, Int32>(repeating: 0)
private var point_y = InlineArray<2049, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var survey: Int32 = 0
  while (survey < 28) {
    var slot: Int32 = 0
    while (slot < 256) {
      buckets[Int(slot)] = 0
      slot = slot + 1
    }
    var entity_id: Int32 = 1
    while (entity_id <= 2048) {
      var x: Int32 = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024
      var y: Int32 = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024
      slot = (y / 64) * 16 + x / 64
      point_x[Int(entity_id)] = x
      point_y[Int(entity_id)] = y
      next_point[Int(entity_id)] = buckets[Int(slot)]
      buckets[Int(slot)] = entity_id
      entity_id = entity_id + 1
    }
    var request: Int32 = 0
    while (request < 160) {
      var x: Int32 = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024
      var y: Int32 = (request * 193 + (request / 17) * 47 + survey * 53) % 1024
      var radius: Int32 = 14 + (request * 13 + survey * 17) % 119
      var cutoff: Int32 = radius * radius
      var closest: Int32 = cutoff + 1
      var count: Int32 = 0
      var low_y: Int32 = 0
      var high_y: Int32 = 15
      var low_x: Int32 = 0
      var high_x: Int32 = 15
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
      var box_y: Int32 = low_y
      while (box_y <= high_y) {
        var box_x: Int32 = low_x
        while (box_x <= high_x) {
          entity_id = buckets[Int(16 * box_y + box_x)]
          while (entity_id > 0) {
            var dx: Int32 = x - point_x[Int(entity_id)]
            var dy: Int32 = y - point_y[Int(entity_id)]
            var distance: Int32 = dx * dx + dy * dy
            if (distance <= cutoff) {
              count = count + 1
              if (distance < closest) {
                closest = distance
              }
            }
            entity_id = next_point[Int(entity_id)]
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
