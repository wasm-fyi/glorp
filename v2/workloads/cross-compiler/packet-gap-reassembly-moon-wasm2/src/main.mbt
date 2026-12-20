// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
///|
pub fn benchmark() -> Int {
  let received : FixedArray[Int] = FixedArray::make(4096, 0)
  let payload_bytes : FixedArray[Int] = FixedArray::make(4096, 0)
  let burst_order : FixedArray[Int] = FixedArray::make(256, 0)
  let mut digest = 17
  let mut stream_id = 0
  while (stream_id < 32) {
    let mut pos = 0
    while (pos < 4096) {
      received[pos] = 0
      payload_bytes[pos] = 0
      pos = pos + 1
    }
    let mut item = 0
    while (item < 256) {
      burst_order[item] = (73 * item + stream_id * 31) % 256
      item = item + 1
    }
    item = 0
    let mut delivered = 0
    let mut duplicates = 0
    while (item < 256) {
      let fragment = burst_order[item]
      let base = fragment * 16
      let mut size = 16 + (fragment * 17 + stream_id * 13) % 27
      if (base + size > 4096) {
        size = 4096 - base
      }
      let mut local_pos = 0
      while (local_pos < size) {
        pos = base + local_pos
        if (received[pos] == 1) {
          duplicates = duplicates + 1
        } else {
          received[pos] = 1
          payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251
        }
        local_pos = local_pos + 1
      }
      let mut open_stream = 1
      let mut flushed = 0
      while (delivered < 4096 && open_stream > 0) {
        if (received[delivered] == 1) {
          digest = mix(digest, payload_bytes[delivered])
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
