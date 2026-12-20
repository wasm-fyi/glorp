module main

__global (
    readings []int
    residuals []int
    packet []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
@[export: 'benchmark']
fn benchmark() int {
    if readings.len == 0 {
        readings = []int{len: 1536, init: 0}
    }
    if residuals.len == 0 {
        residuals = []int{len: 1536, init: 0}
    }
    if packet.len == 0 {
        packet = []int{len: 32768, init: 0}
    }
  mut digest := 17
  mut record_id := 0
  for record_id < 24 {
    mut offset := 0
    mut previous := 1024
    mut i := 0
    for i < 1536 {
      mut sample := 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5)
      sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17)
      mut delta := sample - previous
      mut code := 2 * delta
      if delta < 0 {
        code = 0 - 2 * delta - 1
      }
      readings[i] = sample
      residuals[i] = code
      previous = sample
      i = i + 1
    }
    mut base := 0
    for base < 1536 {
      mut sum := 0
      i = base
      for i < base + 48 {
        sum = sum + residuals[i]
        i = i + 1
      }
      mut divisor := 1
      for divisor * 96 < sum {
        divisor = divisor * 2
      }
      packet[offset] = divisor
      offset = offset + 1
      i = base
      for i < base + 48 {
        mut code := residuals[i]
        mut prefix := code / divisor
        for prefix > 0 {
          packet[offset] = 0
          offset = offset + 1
          prefix = prefix - 1
        }
        packet[offset] = 1
        offset = offset + 1
        mut remain := code % divisor
        mut weight := 1
        for weight < divisor {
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
    for base < 1536 {
      mut divisor := packet[offset]
      offset = offset + 1
      i = base
      for i < base + 48 {
        mut code := 0
        for packet[offset] == 0 {
          code = code + divisor
          offset = offset + 1
        }
        offset = offset + 1
        mut weight := 1
        for weight < divisor {
          code = code + weight * packet[offset]
          offset = offset + 1
          weight = weight * 2
        }
        mut delta := code / 2
        if code % 2 > 0 {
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
