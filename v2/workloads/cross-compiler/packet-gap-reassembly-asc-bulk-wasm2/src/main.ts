// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
const received = new StaticArray<i32>(4096);
const payload_bytes = new StaticArray<i32>(4096);
const burst_order = new StaticArray<i32>(256);
export function benchmark(): i32 {
  let digest = 17;
  let stream_id = 0;
  while (stream_id < 32) {
    memory.fill(changetype<usize>(received), 0, 4096 * 4);
    memory.fill(changetype<usize>(payload_bytes), 0, 4096 * 4);
    let pos = 4096;
    let item = 0;
    while (item < 256) {
      burst_order[item] = (73 * item + stream_id * 31) % 256;
      item = item + 1;
    }
    item = 0;
    let delivered = 0;
    let duplicates = 0;
    while (item < 256) {
      let fragment = burst_order[item];
      let base = fragment * 16;
      let size = 16 + (fragment * 17 + stream_id * 13) % 27;
      if (base + size > 4096) {
        size = 4096 - base;
      }
      let local_pos = 0;
      while (local_pos < size) {
        pos = base + local_pos;
        if (received[pos] == 1) {
          duplicates = duplicates + 1;
        } else {
          received[pos] = 1;
          payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251;
        }
        local_pos = local_pos + 1;
      }
      let open_stream = 1;
      let flushed = 0;
      while (delivered < 4096 && open_stream > 0) {
        if (received[delivered] == 1) {
          digest = mix(digest, payload_bytes[delivered]);
          delivered = delivered + 1;
          flushed = flushed + 1;
        } else {
          open_stream = 0;
        }
      }
      digest = mix(digest, flushed);
      item = item + 1;
    }
    digest = mix(digest, delivered);
    digest = mix(digest, duplicates);
    stream_id = stream_id + 1;
  }
  return digest;
}
