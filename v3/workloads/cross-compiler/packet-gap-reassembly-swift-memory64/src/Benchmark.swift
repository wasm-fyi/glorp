private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
private var received = InlineArray<4096, Int32>(repeating: 0)
private var payload_bytes = InlineArray<4096, Int32>(repeating: 0)
private var burst_order = InlineArray<256, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var stream_id: Int32 = 0
  while (stream_id < 32) {
    var pos: Int32 = 0
    while (pos < 4096) {
      received[Int(pos)] = 0
      payload_bytes[Int(pos)] = 0
      pos = pos + 1
    }
    var item: Int32 = 0
    while (item < 256) {
      burst_order[Int(item)] = (73 * item + stream_id * 31) % 256
      item = item + 1
    }
    item = 0
    var delivered: Int32 = 0
    var duplicates: Int32 = 0
    while (item < 256) {
      var fragment: Int32 = burst_order[Int(item)]
      var base: Int32 = fragment * 16
      var size: Int32 = 16 + (fragment * 17 + stream_id * 13) % 27
      if (base + size > 4096) {
        size = 4096 - base
      }
      var local_pos: Int32 = 0
      while (local_pos < size) {
        pos = base + local_pos
        if (received[Int(pos)] == 1) {
          duplicates = duplicates + 1
        } else {
          received[Int(pos)] = 1
          payload_bytes[Int(pos)] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251
        }
        local_pos = local_pos + 1
      }
      var open_stream: Int32 = 1
      var flushed: Int32 = 0
      while (delivered < 4096 && open_stream > 0) {
        if (received[Int(delivered)] == 1) {
          digest = mix(digest, payload_bytes[Int(delivered)])
          delivered = delivered + 1
          flushed = flushed + 1
        } else {
          open_stream = 0
        }
      }
      digest = mix(digest, flushed)
      item = item + 1
    }
    digest = mix(digest, delivered)
    digest = mix(digest, duplicates)
    stream_id = stream_id + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
