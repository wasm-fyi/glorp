{.push checks: off.}

var received: array[4096, int32]
var payload_bytes: array[4096, int32]
var burst_order: array[256, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var stream_id: int32 = 0
  while (stream_id < 32):
    zeroMem(addr received[0], sizeof(received))
    zeroMem(addr payload_bytes[0], sizeof(payload_bytes))
    var pos: int32 = 4096
    var item: int32 = 0
    while (item < 256):
      burst_order[item] = (73 * item + stream_id * 31) mod 256
      item = item + 1
    item = 0
    var delivered: int32 = 0
    var duplicates: int32 = 0
    while (item < 256):
      var fragment: int32 = burst_order[item]
      var base: int32 = fragment * 16
      var size: int32 = 16 + (fragment * 17 + stream_id * 13) mod 27
      if (base + size > 4096):
        size = 4096 - base
      var local_pos: int32 = 0
      while (local_pos < size):
        pos = base + local_pos
        if (received[pos] == 1):
          duplicates = duplicates + 1
        else:
          received[pos] = 1
          payload_bytes[pos] = (pos * 193 + (pos div 19) * 173 + stream_id * 13) mod 251
        local_pos = local_pos + 1
      var open_stream: int32 = 1
      var flushed: int32 = 0
      while (delivered < 4096 and open_stream > 0):
        if (received[delivered] == 1):
          digest = mix(digest, payload_bytes[delivered])
          delivered = delivered + 1
          flushed = flushed + 1
        else:
          open_stream = 0
      digest = mix(digest, flushed)
      item = item + 1
    digest = mix(digest, delivered)
    digest = mix(digest, duplicates)
    stream_id = stream_id + 1
  return digest
