private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
private var active_heap = InlineArray<2048, Int32>(repeating: 0)
private var start_heads = InlineArray<720, Int32>(repeating: 0)
private var event_links = InlineArray<2048, Int32>(repeating: 0)
private var release_times = InlineArray<2048, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var day: Int32 = 0
  while (day < 24) {
    var minute: Int32 = 0
    while (minute < 720) {
      start_heads[Int(minute)] = 0
      minute = minute + 1
    }
    var event_id: Int32 = 1
    while (event_id < 2048) {
      var start: Int32 = (event_id * 101 + (event_id % 17) * day * 13) % 720
      if (event_id % 5 < 2) {
        start = 220 + event_id % 96
      }
      event_links[Int(event_id)] = start_heads[Int(start)]
      start_heads[Int(start)] = event_id
      release_times[Int(event_id)] = start + 5 + (event_id * 19 + day * 11) % 125
      event_id = event_id + 1
    }
    var used: Int32 = 0
    var peak: Int32 = 0
    minute = 0
    while (minute < 720) {
      var removing: Int32 = 1
      while (removing > 0) {
        if (used == 0) {
          removing = 0
        } else if (active_heap[Int(0)] > minute) {
          removing = 0
        } else {
          used = used - 1
          var replacement: Int32 = active_heap[Int(used)]
          var slot: Int32 = 0
          var fixing: Int32 = 1
          while (fixing > 0) {
            var child: Int32 = 2 * slot + 1
            if (child >= used) {
              fixing = 0
            } else {
              if (child + 1 < used) {
                if (active_heap[Int(child + 1)] < active_heap[Int(child)]) {
                  child = child + 1
                }
              }
              if (active_heap[Int(child)] >= replacement) {
                fixing = 0
              } else {
                active_heap[Int(slot)] = active_heap[Int(child)]
                slot = child
              }
            }
          }
          active_heap[Int(slot)] = replacement
        }
      }
      event_id = start_heads[Int(minute)]
      while (event_id > 0) {
        var release: Int32 = release_times[Int(event_id)]
        var slot: Int32 = used
        var fixing: Int32 = 1
        while (slot > 0 && fixing > 0) {
          var parent: Int32 = (slot - 1) / 2
          if (active_heap[Int(parent)] <= release) {
            fixing = 0
          } else {
            active_heap[Int(slot)] = active_heap[Int(parent)]
            slot = parent
          }
        }
        active_heap[Int(slot)] = release
        used = used + 1
        if (used > peak) {
          peak = used
        }
        event_id = event_links[Int(event_id)]
      }
      digest = mix(digest, used)
      minute = minute + 1
    }
    digest = mix(digest, peak)
    day = day + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
