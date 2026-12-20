#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut EXTREMA: [i32; 3072] = [0; 3072];
static mut CYCLE_HISTOGRAM: [i32; 144] = [0; 144];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(CYCLE_HISTOGRAM).cast::<i32>(), 0, 144);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut sensor: i32 = 0;
  while sensor < 32 {
    reset_working_set();
    let mut bucket: i32 = 144;
    let mut count: i32 = 0;
    let mut direction: i32 = 0;
    let mut prev: i32 = 0;
    let mut sample: i32 = 0;
    while sample < 3072 {
      let mut phase: i32 = (sample * (3 + (sensor % 5))) % 190;
      if phase > 95 {
        phase = 190 - phase;
      }
      let mut reading: i32 = (768 + (phase * (5 + ((sample / 317) % 5)))) + (((sample * 19) + (sensor * 71)) % 143);
      let mut following: i32 = 0;
      if reading > prev {
        following = 1;
      } else if reading < prev {
        following = 2;
      }
      let mut reversal: i32 = 0;
      if sample == 0 {
        reversal = 1;
        following = 0;
        prev = reading;
      } else if (direction != 0 && following != 0 && direction != following) {
        reversal = 1;
      }
      if reversal > 0 {
        EXTREMA[(count) as usize] = prev;
        count = count + 1;
        let mut more: i32 = 1;
        while (count >= 4 && more > 0) {
          let mut left: i32 = EXTREMA[(count - 3) as usize] - EXTREMA[(count - 4) as usize];
          let mut middle: i32 = EXTREMA[(count - 2) as usize] - EXTREMA[(count - 3) as usize];
          let mut right: i32 = EXTREMA[(count - 1) as usize] - EXTREMA[(count - 2) as usize];
          if left < 0 {
            left = 0 - left;
          }
          if middle < 0 {
            middle = 0 - middle;
          }
          if right < 0 {
            right = 0 - right;
          }
          if (middle <= left && middle <= right) {
            bucket = middle / 8;
            CYCLE_HISTOGRAM[(bucket) as usize] = CYCLE_HISTOGRAM[(bucket) as usize] + 2;
            EXTREMA[(count - 3) as usize] = EXTREMA[(count - 1) as usize];
            count = count - 2;
          } else {
            more = 0;
          }
        }
      }
      if following > 0 {
        direction = following;
      }
      prev = reading;
      sample = sample + 1;
    }
    if prev != EXTREMA[(count - 1) as usize] {
      EXTREMA[(count) as usize] = prev;
      count = count + 1;
    }
    let mut i: i32 = 1;
    while i < count {
      let mut partial: i32 = EXTREMA[(i) as usize] - EXTREMA[(i - 1) as usize];
      if partial < 0 {
        partial = 0 - partial;
      }
      bucket = partial / 8;
      CYCLE_HISTOGRAM[(bucket) as usize] = CYCLE_HISTOGRAM[(bucket) as usize] + 1;
      i = i + 1;
    }
    bucket = 0;
    while bucket < 144 {
      digest = mix(digest, CYCLE_HISTOGRAM[(bucket) as usize]);
      bucket = bucket + 1;
    }
    sensor = sensor + 1;
  }
  return digest;
}
