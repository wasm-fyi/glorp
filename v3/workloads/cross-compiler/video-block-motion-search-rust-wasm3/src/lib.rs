#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut FIRST_FRAME: [i32; 3072] = [0; 3072];
static mut SECOND_FRAME: [i32; 3072] = [0; 3072];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut pair_id: i32 = 0;
  while pair_id < 18 {
    let mut sample: i32 = 0;
    while sample < 3072 {
      let mut y: i32 = sample / 64;
      let mut x: i32 = sample % 64;
      FIRST_FRAME[(sample) as usize] = ((((x * 97) + (y * 131)) + (((x / 9) * (y / 7)) * 43)) + (pair_id * 19)) % 256;
      sample = sample + 1;
    }
    sample = 0;
    while sample < 3072 {
      let mut y: i32 = sample / 64;
      let mut x: i32 = sample % 64;
      let mut sx: i32 = ((((x + 64) + ((x / 21) * 2)) - (pair_id % 5)) - 1) % 64;
      let mut sy: i32 = ((((y + 48) + ((y / 17) * 3)) - (pair_id % 7)) - 1) % 48;
      SECOND_FRAME[(sample) as usize] = (FIRST_FRAME[((sy * 64) + sx) as usize] + (((sample * 17) + (pair_id * 19)) % 7)) % 256;
      sample = sample + 1;
    }
    let mut y: i32 = 4;
    while y < 36 {
      let mut x: i32 = 4;
      while x < 52 {
        let mut vertical: i32 = 0;
        let mut winner: i32 = 100000;
        let mut mv: i32 = 0;
        while vertical < 9 {
          let mut horizontal: i32 = 0;
          while horizontal < 9 {
            let mut fx: i32 = (x + horizontal) - 4;
            let mut fy: i32 = (y + vertical) - 4;
            let mut error_value: i32 = 0;
            let mut j: i32 = 0;
            while j < 8 {
              let mut i: i32 = 0;
              while i < 8 {
                let mut diff: i32 = FIRST_FRAME[((((fy + j) * 64) + fx) + i) as usize] - SECOND_FRAME[((((y + j) * 64) + x) + i) as usize];
                if diff < 0 {
                  diff = 0 - diff;
                }
                error_value = error_value + diff;
                i = i + 1;
              }
              j = j + 1;
            }
            let mut dx: i32 = horizontal - 4;
            let mut dy: i32 = vertical - 4;
            error_value = ((error_value * 17) + (dx * dx)) + (dy * dy);
            if error_value < winner {
              winner = error_value;
              mv = (9 * vertical) + horizontal;
            }
            horizontal = horizontal + 1;
          }
          vertical = vertical + 1;
        }
        digest = mix(digest, mv);
        digest = mix(digest, winner);
        x = x + 8;
      }
      y = y + 8;
    }
    pair_id = pair_id + 1;
  }
  return digest;
}
