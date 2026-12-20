// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
///|
pub fn benchmark() -> Int {
  let readings : FixedArray[Int] = FixedArray::make(1536, 0)
  let residuals : FixedArray[Int] = FixedArray::make(1536, 0)
  let packet : FixedArray[Int] = FixedArray::make(32768, 0)
  let mut digest = 17
  let mut record_id = 0
  while (record_id < 24) {
    let mut offset = 0
    let mut previous = 1024
    let mut i = 0
    while (i < 1536) {
      let mut sample = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5)
      sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17)
      let delta = sample - previous
      let mut code = 2 * delta
      if (delta < 0) {
        code = 0 - 2 * delta - 1
      }
      readings[i] = sample
      residuals[i] = code
      previous = sample
      i = i + 1
    }
    let mut base = 0
    while (base < 1536) {
      let mut sum = 0
      i = base
      while (i < base + 48) {
        sum = sum + residuals[i]
        i = i + 1
      }
      let mut divisor = 1
      while (divisor * 96 < sum) {
        divisor = divisor * 2
      }
      packet[offset] = divisor
      offset = offset + 1
      i = base
      while (i < base + 48) {
        let code = residuals[i]
        let mut prefix = code / divisor
        while (prefix > 0) {
          packet[offset] = 0
          offset = offset + 1
          prefix = prefix - 1
        }
        packet[offset] = 1
        offset = offset + 1
        let remain = code % divisor
        let mut weight = 1
        while (weight < divisor) {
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
    while (base < 1536) {
      let divisor = packet[offset]
      offset = offset + 1
      i = base
      while (i < base + 48) {
        let mut code = 0
        while (packet[offset] == 0) {
          code = code + divisor
          offset = offset + 1
        }
        offset = offset + 1
        let mut weight = 1
        while (weight < divisor) {
          code = code + weight * packet[offset]
          offset = offset + 1
          weight = weight * 2
        }
        let mut delta = code / 2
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
