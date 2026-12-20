var received: [4096]i32 = @splat(0);
var payload_bytes: [4096]i32 = @splat(0);
var burst_order: [256]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var stream_id: i32 = 0;
  while (stream_id < 32) {
    var pos: i32 = 0;
    while (pos < 4096) {
      received[@intCast(pos)] = 0;
      payload_bytes[@intCast(pos)] = 0;
      pos = pos + 1;
    }
    var item: i32 = 0;
    while (item < 256) {
      burst_order[@intCast(item)] = @rem(((73 * item) + (stream_id * 31)), 256);
      item = item + 1;
    }
    item = 0;
    var delivered: i32 = 0;
    var duplicates: i32 = 0;
    while (item < 256) {
      const fragment: i32 = burst_order[@intCast(item)];
      const base: i32 = fragment * 16;
      var size: i32 = 16 + @rem(((fragment * 17) + (stream_id * 13)), 27);
      if ((base + size) > 4096) {
        size = 4096 - base;
      }
      var local_pos: i32 = 0;
      while (local_pos < size) {
        pos = base + local_pos;
        if (received[@intCast(pos)] == 1) {
          duplicates = duplicates + 1;
        } else {
          received[@intCast(pos)] = 1;
          payload_bytes[@intCast(pos)] = @rem((((pos * 193) + (@divTrunc(pos, 19) * 173)) + (stream_id * 13)), 251);
        }
        local_pos = local_pos + 1;
      }
      var open_stream: i32 = 1;
      var flushed: i32 = 0;
      while ((delivered < 4096 and open_stream > 0)) {
        if (received[@intCast(delivered)] == 1) {
          digest = mix(digest, payload_bytes[@intCast(delivered)]);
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
