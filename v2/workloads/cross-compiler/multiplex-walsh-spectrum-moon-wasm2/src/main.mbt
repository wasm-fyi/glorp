// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
///|
pub fn benchmark() -> Int {
  let sample_block : FixedArray[Int] = FixedArray::make(256, 0)
  let power : FixedArray[Int] = FixedArray::make(256, 0)
  let mut digest = 17
  let mut instrument = 0
  while (instrument < 32) {
    let mut bin = 0
    while (bin < 256) {
      power[bin] = 0
      bin = bin + 1
    }
    let mut frame = 0
    while (frame < 24) {
      let mut sample = 0
      while (sample < 256) {
        let mut carriers = 0
        let mut lane = 1
        while (lane <= 8) {
          let mut speaker = (instrument * 37 + frame * 11 + lane * 53) % 256
          let mut code_sign = 1
          let mut address = sample
          while (address > 0 && speaker > 0) {
            if (address % 2 == 1 && speaker % 2 == 1) {
              code_sign = 0 - code_sign
            }
            address = address / 2
            speaker = speaker / 2
          }
          carriers = carriers + code_sign * (13 + lane * lane + frame % 7)
          lane = lane + 1
        }
        sample_block[sample] = carriers + (sample * 31 + instrument * 13 + frame * 17) % 61 - 30
        sample = sample + 1
      }
      let mut stride = 1
      while (stride < 256) {
        let mut group = 0
        while (group < 256) {
          let mut item = 0
          while (item < stride) {
            let left = group + item
            let right = left + stride
            let a = sample_block[left]
            let b = sample_block[right]
            sample_block[left] = a + b
            sample_block[right] = a - b
            item = item + 1
          }
          group = group + stride * 2
        }
        stride = stride * 2
      }
      bin = 0
      while (bin < 256) {
        let mut coefficient = sample_block[bin]
        if (coefficient < 0) {
          coefficient = 0 - coefficient
        }
        power[bin] = power[bin] + coefficient
        bin = bin + 1
      }
      frame = frame + 1
    }
    let mut place = 0
    while (place < 12) {
      let mut best = 0
      bin = 1
      while (bin < 256) {
        if (power[bin] > power[best]) {
          best = bin
        }
        bin = bin + 1
      }
      digest = mix(digest, best)
      digest = mix(digest, power[best])
      power[best] = 0
      place = place + 1
    }
    instrument = instrument + 1
  }
  return digest
}
