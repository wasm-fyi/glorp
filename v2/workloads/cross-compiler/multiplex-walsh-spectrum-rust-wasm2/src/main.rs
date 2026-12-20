#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut SAMPLE_BLOCK: [i32; 256] = [0; 256];
static mut POWER: [i32; 256] = [0; 256];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(POWER).cast::<i32>(), 0, 256);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut instrument: i32 = 0;
  while instrument < 32 {
    reset_working_set();
    let mut bin: i32 = 256;
    let mut frame: i32 = 0;
    while frame < 24 {
      let mut sample: i32 = 0;
      while sample < 256 {
        let mut carriers: i32 = 0;
        let mut lane: i32 = 1;
        while lane <= 8 {
          let mut speaker: i32 = (((instrument * 37) + (frame * 11)) + (lane * 53)) % 256;
          let mut code_sign: i32 = 1;
          let mut address: i32 = sample;
          while (address > 0 && speaker > 0) {
            if ((address % 2) == 1 && (speaker % 2) == 1) {
              code_sign = 0 - code_sign;
            }
            address = address / 2;
            speaker = speaker / 2;
          }
          carriers = carriers + (code_sign * ((13 + (lane * lane)) + (frame % 7)));
          lane = lane + 1;
        }
        SAMPLE_BLOCK[(sample) as usize] = (carriers + ((((sample * 31) + (instrument * 13)) + (frame * 17)) % 61)) - 30;
        sample = sample + 1;
      }
      let mut stride: i32 = 1;
      while stride < 256 {
        let mut group: i32 = 0;
        while group < 256 {
          let mut item: i32 = 0;
          while item < stride {
            let mut left: i32 = group + item;
            let mut right: i32 = left + stride;
            let mut a: i32 = SAMPLE_BLOCK[(left) as usize];
            let mut b: i32 = SAMPLE_BLOCK[(right) as usize];
            SAMPLE_BLOCK[(left) as usize] = a + b;
            SAMPLE_BLOCK[(right) as usize] = a - b;
            item = item + 1;
          }
          group = group + (stride * 2);
        }
        stride = stride * 2;
      }
      bin = 0;
      while bin < 256 {
        let mut coefficient: i32 = SAMPLE_BLOCK[(bin) as usize];
        if coefficient < 0 {
          coefficient = 0 - coefficient;
        }
        POWER[(bin) as usize] = POWER[(bin) as usize] + coefficient;
        bin = bin + 1;
      }
      frame = frame + 1;
    }
    let mut place: i32 = 0;
    while place < 12 {
      let mut best: i32 = 0;
      bin = 1;
      while bin < 256 {
        if POWER[(bin) as usize] > POWER[(best) as usize] {
          best = bin;
        }
        bin = bin + 1;
      }
      digest = mix(digest, best);
      digest = mix(digest, POWER[(best) as usize]);
      POWER[(best) as usize] = 0;
      place = place + 1;
    }
    instrument = instrument + 1;
  }
  return digest;
}
