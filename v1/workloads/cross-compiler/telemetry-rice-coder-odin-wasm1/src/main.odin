package main

readings: [1536]i32
residuals: [1536]i32
packet: [32768]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  record_id: i32 = 0
  for (record_id < 24) {
    offset: i32 = 0
    previous: i32 = 1024
    i: i32 = 0
    for (i < 1536) {
      sample: i32 = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5)
      sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17)
      delta: i32 = sample - previous
      code: i32 = 2 * delta
      if (delta < 0) {
        code = 0 - 2 * delta - 1
      }
      readings[i] = sample
      residuals[i] = code
      previous = sample
      i = i + 1
    }
    base: i32 = 0
    for (base < 1536) {
      sum: i32 = 0
      i = base
      for (i < base + 48) {
        sum = sum + residuals[i]
        i = i + 1
      }
      divisor: i32 = 1
      for (divisor * 96 < sum) {
        divisor = divisor * 2
      }
      packet[offset] = divisor
      offset = offset + 1
      i = base
      for (i < base + 48) {
        code: i32 = residuals[i]
        prefix: i32 = code / divisor
        for (prefix > 0) {
          packet[offset] = 0
          offset = offset + 1
          prefix = prefix - 1
        }
        packet[offset] = 1
        offset = offset + 1
        remain: i32 = code % divisor
        weight: i32 = 1
        for (weight < divisor) {
          packet[offset] = (remain / weight) % 2
          offset = offset + 1
          weight = weight * 2
        }
        i = i + 1
      }
      base = base + 48
    }
    digest = mix(digest, offset)
    previous = 1024
    offset = 0
    base = 0
    for (base < 1536) {
      divisor: i32 = packet[offset]
      offset = offset + 1
      i = base
      for (i < base + 48) {
        code: i32 = 0
        for (packet[offset] == 0) {
          code = code + divisor
          offset = offset + 1
        }
        offset = offset + 1
        weight: i32 = 1
        for (weight < divisor) {
          code = code + weight * packet[offset]
          offset = offset + 1
          weight = weight * 2
        }
        delta: i32 = code / 2
        if (code % 2 > 0) {
          delta = 0 - delta - 1
        }
        previous = previous + delta
        digest = mix(digest, previous + readings[i])
        i = i + 1
      }
      base = base + 48
    }
    record_id = record_id + 1
  }
  return digest
}
