private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
private var x_values = InlineArray<768, Int32>(repeating: 0)
private var y_values = InlineArray<768, Int32>(repeating: 0)
private var bucket_head = InlineArray<1024, Int32>(repeating: 0)
private var bucket_next = InlineArray<769, Int32>(repeating: 0)
private var hull_stack = InlineArray<1536, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var parcel: Int32 = 0
  while (parcel < 26) {
    var x: Int32 = 0
    while (x < 1024) {
      bucket_head[Int(x)] = 0
      x = x + 1
    }
    var point: Int32 = 1
    while (point <= 768) {
      x = (point * 89 + parcel * 31) % 1024
      bucket_next[Int(point)] = bucket_head[Int(x)]
      bucket_head[Int(x)] = point
      point = point + 1
    }
    x = 0
    point = 0
    while (x < 1024) {
      var candidate: Int32 = bucket_head[Int(x)]
      if (candidate > 0) {
        x_values[Int(point)] = x
        y_values[Int(point)] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024
        point = point + 1
      }
      x = x + 1
    }
    var used: Int32 = 0
    var pass_id: Int32 = 0
    while (pass_id < 2) {
      var c: Int32 = 0
      var threshold: Int32 = used
      while (c < point) {
        var i: Int32 = c
        if (pass_id > 0) {
          i = point - c - 1
        }
        var dropping: Int32 = 1
        while (used >= threshold + 2 && dropping > 0) {
          var a: Int32 = hull_stack[Int(used - 2)]
          var b: Int32 = hull_stack[Int(used - 1)]
          var turn: Int32 = (x_values[Int(b)] - x_values[Int(a)]) * (y_values[Int(i)] - y_values[Int(a)]) - (y_values[Int(b)] - y_values[Int(a)]) * (x_values[Int(i)] - x_values[Int(a)])
          if (turn <= 0) {
            used = used - 1
          } else {
            dropping = 0
          }
        }
        hull_stack[Int(used)] = i
        used = used + 1
        c = c + 1
      }
      used = used - 1
      pass_id = pass_id + 1
    }
    var i: Int32 = 0
    var area2: Int32 = 0
    while (i < used) {
      var current: Int32 = hull_stack[Int(i)]
      var successor: Int32 = hull_stack[Int((i + 1) % used)]
      area2 = area2 + x_values[Int(current)] * y_values[Int(successor)] - y_values[Int(current)] * x_values[Int(successor)]
      i = i + 1
    }
    digest = mix(digest, used)
    digest = mix(digest, area2)
    parcel = parcel + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
