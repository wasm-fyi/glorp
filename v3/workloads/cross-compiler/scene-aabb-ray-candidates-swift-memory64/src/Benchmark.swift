private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
private var min_x = InlineArray<512, Int32>(repeating: 0)
private var max_x = InlineArray<512, Int32>(repeating: 0)
private var min_y = InlineArray<512, Int32>(repeating: 0)
private var max_y = InlineArray<512, Int32>(repeating: 0)
private var pending = InlineArray<512, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var scene: Int32 = 0
  while (scene < 26) {
    var item: Int32 = 0
    while (item < 256) {
      var sector_x: Int32 = (item / 16) % 4
      var sector_y: Int32 = (item / 64) % 4
      var x: Int32 = sector_x * 128 + (item * 97 + scene * 71) % 113
      var y: Int32 = sector_y * 128 + (item * 71 + scene * 97) % 113
      min_x[Int(256 + item)] = x
      min_y[Int(256 + item)] = y
      max_x[Int(256 + item)] = x + 4 + (item * 43 + scene * 17) % 29
      max_y[Int(256 + item)] = y + 4 + (item * 37 + scene * 23) % 25
      item = item + 1
    }
    var node_id: Int32 = 255
    while (node_id > 0) {
      var left: Int32 = 2 * node_id
      var right: Int32 = left + 1
      min_x[Int(node_id)] = min_x[Int(left)]
      min_y[Int(node_id)] = min_y[Int(left)]
      max_x[Int(node_id)] = max_x[Int(left)]
      max_y[Int(node_id)] = max_y[Int(left)]
      if (min_x[Int(right)] < min_x[Int(node_id)]) {
        min_x[Int(node_id)] = min_x[Int(right)]
      }
      if (min_y[Int(right)] < min_y[Int(node_id)]) {
        min_y[Int(node_id)] = min_y[Int(right)]
      }
      if (max_x[Int(right)] > max_x[Int(node_id)]) {
        max_x[Int(node_id)] = max_x[Int(right)]
      }
      if (max_y[Int(right)] > max_y[Int(node_id)]) {
        max_y[Int(node_id)] = max_y[Int(right)]
      }
      node_id = node_id - 1
    }
    var ray_id: Int32 = 0
    while (ray_id < 320) {
      var x: Int32 = (ray_id * 29 + scene * 47) % 99
      var y: Int32 = (ray_id * 31 + scene * 67 + (ray_id / 17) * 13) % 512
      var slope: Int32 = (ray_id * 53 + scene * 23) % 145 - 72
      var hits: Int32 = 0
      var hit_ids: Int32 = 0
      pending[Int(0)] = 1
      var depth: Int32 = 1
      while (depth > 0) {
        depth = depth - 1
        node_id = pending[Int(depth)]
        var start_x: Int32 = min_x[Int(node_id)]
        var stop_x: Int32 = max_x[Int(node_id)]
        if (x > start_x) {
          start_x = x
        }
        if (start_x <= stop_x) {
          var at_start: Int32 = 64 * y + slope * (start_x - x)
          var at_stop: Int32 = 64 * y + slope * (stop_x - x)
          var bottom: Int32 = at_start
          var top: Int32 = at_stop
          if (at_start > at_stop) {
            bottom = at_stop
            top = at_start
          }
          if (top >= 64 * min_y[Int(node_id)] && bottom <= 64 * max_y[Int(node_id)]) {
            if (node_id >= 256) {
              hits = hits + 1
              hit_ids = hit_ids + node_id - 255
            } else {
              pending[Int(depth)] = 2 * node_id + 1
              pending[Int(depth + 1)] = 2 * node_id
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
