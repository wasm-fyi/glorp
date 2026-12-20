package main

var signal_block [4128]int32
var filter_tap [32]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var track int32 = 0
  for (track < 30) {
    var slot int32 = 0
    for (slot < 32) {
      var distance int32 = slot
      if (slot >= 16) {
        distance = 31 - slot
      }
      var coefficient int32 = distance * (distance + 1)
      if (distance % 6 < 3 && distance < 12) {
        coefficient = 0 - coefficient
      }
      filter_tap[slot] = coefficient
      signal_block[slot] = 0
      slot = slot + 1
    }
    var i int32 = 0
    for (i < 4096) {
      var phase int32 = (i * (31 + track % 11)) % 1024
      if (phase >= 512) {
        phase = 1023 - phase
      }
      var overtone int32 = (i * (47 + track % 13) + (i / 79) * 17) % 576
      if (overtone >= 288) {
        overtone = 575 - overtone
      }
      signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89
      i = i + 1
    }
    var current int32 = 0
    for (current < 4096) {
      var phase int32 = 0
      var filtered int32 = 0
      for (phase < 4) {
        slot = phase
        var partial int32 = 0
        for (slot < 32) {
          partial = partial + filter_tap[slot] * signal_block[current + 32 - slot]
          slot = slot + 4
        }
        filtered = filtered + partial
        phase = phase + 1
      }
      var sample int32 = filtered / 256
      if (sample > 16000) {
        var excess int32 = sample - 16000
        sample = 16000 + excess / 4
      } else if (sample < -16000) {
        var excess int32 = sample + 16000
        sample = -16000 + excess / 4
      }
      digest = mix(digest, sample + 65536)
      current = current + 4
    }
    track = track + 1
  }
  return digest
}

func main() {}
