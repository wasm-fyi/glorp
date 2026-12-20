private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Counts intersecting service zones in building plans with bucketed start events and an active box set.
private var head_at = InlineArray<256, Int32>(repeating: 0)
private var next_box = InlineArray<1025, Int32>(repeating: 0)
private var right_edge = InlineArray<1025, Int32>(repeating: 0)
private var top_edge = InlineArray<1025, Int32>(repeating: 0)
private var bottom_edge = InlineArray<1025, Int32>(repeating: 0)
private var active_box = InlineArray<1025, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var floor_id: Int32 = 0
  while (floor_id < 24) {
    var x: Int32 = 0
    while (x < 256) {
      head_at[Int(x)] = 0
      x = x + 1
    }
    var box: Int32 = 1
    while (box <= 1024) {
      x = ((box * 37 + floor_id * 43) + (box / 13) * 17) % 256
      var y: Int32 = (box * 79 + floor_id * 11 + (box % 17) * 7) % 512
      right_edge[Int(box)] = x + 2 + (box * 13 + floor_id) % 35
      bottom_edge[Int(box)] = y
      top_edge[Int(box)] = y + 2 + (box * 11 + floor_id * 17) % 50
      next_box[Int(box)] = head_at[Int(x)]
      head_at[Int(x)] = box
      box = box + 1
    }
    var active_count: Int32 = 0
    x = 0
    while (x < 256) {
      var old: Int32 = 0
      var kept: Int32 = 0
      while (old < active_count) {
        box = active_box[Int(old)]
        if (right_edge[Int(box)] > x) {
          active_box[Int(kept)] = box
          kept = kept + 1
        }
        old = old + 1
      }
      active_count = kept
      box = head_at[Int(x)]
      while (box > 0) {
        var overlaps: Int32 = 0
        var covered: Int32 = 0
        var i: Int32 = 0
        while (i < active_count) {
          var other: Int32 = active_box[Int(i)]
          var y_lo: Int32 = bottom_edge[Int(box)]
          var y_hi: Int32 = top_edge[Int(box)]
          if (bottom_edge[Int(other)] > y_lo) {
            y_lo = bottom_edge[Int(other)]
          }
          if (top_edge[Int(other)] < y_hi) {
            y_hi = top_edge[Int(other)]
          }
          if (y_lo < y_hi) {
            overlaps = overlaps + 1
            var right: Int32 = right_edge[Int(box)]
            if (right_edge[Int(other)] < right) {
              right = right_edge[Int(other)]
            }
            covered = covered + (right - x) * (y_hi - y_lo)
          }
          i = i + 1
        }
        digest = mix(digest, overlaps)
        digest = mix(digest, covered)
        active_box[Int(active_count)] = box
        active_count = active_count + 1
        box = next_box[Int(box)]
      }
      x = x + 1
    }
    floor_id = floor_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
