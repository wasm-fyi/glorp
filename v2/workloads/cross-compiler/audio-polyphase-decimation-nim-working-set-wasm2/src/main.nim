proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var signal_block: array[4128, int32]
var filter_tap: array[32, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var track: int32 = 0
  while (track < 30):
    glorpBulkFill(addr signal_block[0], 0, csize_t(32 * 4))
    var slot: int32 = 0
    while (slot < 32):
      var distance: int32 = slot
      if (slot >= 16):
        distance = 31 - slot
      var coefficient: int32 = distance * (distance + 1)
      if (distance mod 6 < 3 and distance < 12):
        coefficient = 0 - coefficient
      filter_tap[slot] = coefficient
      slot = slot + 1
    var i: int32 = 0
    while (i < 4096):
      var phase: int32 = (i * (31 + track mod 11)) mod 1024
      if (phase >= 512):
        phase = 1023 - phase
      var overtone: int32 = (i * (47 + track mod 13) + (i div 79) * 17) mod 576
      if (overtone >= 288):
        overtone = 575 - overtone
      signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) mod 89
      i = i + 1
    var current: int32 = 0
    while (current < 4096):
      var phase: int32 = 0
      var filtered: int32 = 0
      while (phase < 4):
        slot = phase
        var partial: int32 = 0
        while (slot < 32):
          partial = partial + filter_tap[slot] * signal_block[current + 32 - slot]
          slot = slot + 4
        filtered = filtered + partial
        phase = phase + 1
      var sample: int32 = filtered div 256
      if (sample > 16000):
        var excess: int32 = sample - 16000
        sample = 16000 + excess div 4
      elif (sample < -16000):
        var excess: int32 = sample + 16000
        sample = -16000 + excess div 4
      digest = mix(digest, sample + 65536)
      current = current + 4
    track = track + 1
  return digest
