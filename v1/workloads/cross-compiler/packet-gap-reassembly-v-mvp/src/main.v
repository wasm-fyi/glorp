module main

__global (
    received []int
    payload_bytes []int
    burst_order []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
@[export: 'benchmark']
fn benchmark() int {
    if received.len == 0 {
        received = []int{len: 4096, init: 0}
    }
    if payload_bytes.len == 0 {
        payload_bytes = []int{len: 4096, init: 0}
    }
    if burst_order.len == 0 {
        burst_order = []int{len: 256, init: 0}
    }
  mut digest := 17
  mut stream_id := 0
  for stream_id < 32 {
    mut pos := 0
    for pos < 4096 {
      received[pos] = 0
      payload_bytes[pos] = 0
      pos = pos + 1
    }
    mut item := 0
    for item < 256 {
      burst_order[item] = (73 * item + stream_id * 31) % 256
      item = item + 1
    }
    item = 0
    mut delivered := 0
    mut duplicates := 0
    for item < 256 {
      mut fragment := burst_order[item]
      mut base := fragment * 16
      mut size := 16 + (fragment * 17 + stream_id * 13) % 27
      if base + size > 4096 {
        size = 4096 - base
      }
      mut local_pos := 0
      for local_pos < size {
        pos = base + local_pos
        if received[pos] == 1 {
          duplicates = duplicates + 1
        } else {
          received[pos] = 1
          payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251
        }
        local_pos = local_pos + 1
      }
      mut open_stream := 1
      mut flushed := 0
      for delivered < 4096 && open_stream > 0 {
        if received[delivered] == 1 {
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
