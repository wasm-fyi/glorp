#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut READINGS: [i32; 1536] = [0; 1536];
static mut RESIDUALS: [i32; 1536] = [0; 1536];
static mut PACKET: [i32; 32768] = [0; 32768];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut record_id: i32 = 0;
  while record_id < 24 {
    let mut offset: i32 = 0;
    let mut previous: i32 = 1024;
    let mut i: i32 = 0;
    while i < 1536 {
      let mut sample: i32 = (960 + ((i / 48) * 7)) + ((i % 48) * (1 + ((record_id + (i / 193)) % 5)));
      sample = sample + (((i * 11) + (record_id * 31)) % (3 + ((i / 128) % 17)));
      let mut delta: i32 = sample - previous;
      let mut code: i32 = 2 * delta;
      if delta < 0 {
        code = (0 - (2 * delta)) - 1;
      }
      READINGS[(i) as usize] = sample;
      RESIDUALS[(i) as usize] = code;
      previous = sample;
      i = i + 1;
    }
    let mut base: i32 = 0;
    while base < 1536 {
      let mut sum: i32 = 0;
      i = base;
      while i < (base + 48) {
        sum = sum + RESIDUALS[(i) as usize];
        i = i + 1;
      }
      let mut divisor: i32 = 1;
      while (divisor * 96) < sum {
        divisor = divisor * 2;
      }
      PACKET[(offset) as usize] = divisor;
      offset = offset + 1;
      i = base;
      while i < (base + 48) {
        let mut code: i32 = RESIDUALS[(i) as usize];
        let mut prefix: i32 = code / divisor;
        while prefix > 0 {
          PACKET[(offset) as usize] = 0;
          offset = offset + 1;
          prefix = prefix - 1;
        }
        PACKET[(offset) as usize] = 1;
        offset = offset + 1;
        let mut remain: i32 = code % divisor;
        let mut weight: i32 = 1;
        while weight < divisor {
          PACKET[(offset) as usize] = (remain / weight) % 2;
          offset = offset + 1;
          weight = weight * 2;
        }
        i = i + 1;
      }
      base = base + 48;
    }
    digest = mix(digest, offset);
    previous = 1024;
    offset = 0;
    base = 0;
    while base < 1536 {
      let mut divisor: i32 = PACKET[(offset) as usize];
      offset = offset + 1;
      i = base;
      while i < (base + 48) {
        let mut code: i32 = 0;
        while PACKET[(offset) as usize] == 0 {
          code = code + divisor;
          offset = offset + 1;
        }
        offset = offset + 1;
        let mut weight: i32 = 1;
        while weight < divisor {
          code = code + (weight * PACKET[(offset) as usize]);
          offset = offset + 1;
          weight = weight * 2;
        }
        let mut delta: i32 = code / 2;
        if (code % 2) > 0 {
          delta = (0 - delta) - 1;
        }
        previous = previous + delta;
        digest = mix(digest, (previous + READINGS[(i) as usize]));
        i = i + 1;
      }
      base = base + 48;
    }
    record_id = record_id + 1;
  }
  return digest;
}
