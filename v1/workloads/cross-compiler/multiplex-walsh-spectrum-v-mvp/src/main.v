module main

__global (
    sample_block []int
    power []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
@[export: 'benchmark']
fn benchmark() int {
    if sample_block.len == 0 {
        sample_block = []int{len: 256, init: 0}
    }
    if power.len == 0 {
        power = []int{len: 256, init: 0}
    }
  mut digest := 17
  mut instrument := 0
  for instrument < 32 {
    mut bin := 0
    for bin < 256 {
      power[bin] = 0
      bin = bin + 1
    }
    mut frame := 0
    for frame < 24 {
      mut sample := 0
      for sample < 256 {
        mut carriers := 0
        mut lane := 1
        for lane <= 8 {
          mut speaker := (instrument * 37 + frame * 11 + lane * 53) % 256
          mut code_sign := 1
          mut address := sample
          for address > 0 && speaker > 0 {
            if address % 2 == 1 && speaker % 2 == 1 {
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
      mut stride := 1
      for stride < 256 {
        mut group := 0
        for group < 256 {
          mut item := 0
          for item < stride {
            mut left := group + item
            mut right := left + stride
            mut a := sample_block[left]
            mut b := sample_block[right]
            sample_block[left] = a + b
            sample_block[right] = a - b
            item = item + 1
          }
          group = group + stride * 2
        }
        stride = stride * 2
      }
      bin = 0
      for bin < 256 {
        mut coefficient := sample_block[bin]
        if coefficient < 0 {
          coefficient = 0 - coefficient
        }
        power[bin] = power[bin] + coefficient
        bin = bin + 1
      }
      frame = frame + 1
    }
    mut place := 0
    for place < 12 {
      mut best := 0
      bin = 1
      for bin < 256 {
        if power[bin] > power[best] {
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
