package main

received: [4096]i32
payload_bytes: [4096]i32
burst_order: [256]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  stream_id: i32 = 0
  for (stream_id < 32) {
    pos: i32 = 0
    for (pos < 4096) {
      received[pos] = 0
      payload_bytes[pos] = 0
      pos = pos + 1
    }
    item: i32 = 0
    for (item < 256) {
      burst_order[item] = (73 * item + stream_id * 31) % 256
      item = item + 1
    }
    item = 0
    delivered: i32 = 0
    duplicates: i32 = 0
    for (item < 256) {
      fragment: i32 = burst_order[item]
      base: i32 = fragment * 16
      size: i32 = 16 + (fragment * 17 + stream_id * 13) % 27
      if (base + size > 4096) {
        size = 4096 - base
      }
      local_pos: i32 = 0
      for (local_pos < size) {
        pos = base + local_pos
        if (received[pos] == 1) {
          duplicates = duplicates + 1
        } else {
          received[pos] = 1
          payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251
        }
        local_pos = local_pos + 1
      }
      open_stream: i32 = 1
      flushed: i32 = 0
      for (delivered < 4096 && open_stream > 0) {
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
