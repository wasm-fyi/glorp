#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut COVERAGE_MASK: [i32; 4096] = [0; 4096];
static mut PENDING_MASK: [i32; 4096] = [0; 4096];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 25 {
    let mut pixel: i32 = 0;
    while pixel < 4096 {
      let mut x: i32 = pixel % 64;
      let mut y: i32 = pixel / 64;
      let mut footprint: i32 = (((((x / 9) * (y / 7)) + (frame * (y / 11))) + (x * 3)) + (y * 5)) % 47;
      let mut assigned: i32 = 0;
      if (footprint < 18 || ((((x + y) + frame) % 16) < 10 && (((x + (3 * y)) + frame) % 37) < 25)) {
        assigned = 1;
      }
      if ((((x * 13) + (y * 19)) + (frame * 17)) % 61) < 4 {
        assigned = 1 - assigned;
      }
      COVERAGE_MASK[(pixel) as usize] = assigned;
      pixel = pixel + 1;
    }
    let mut phase: i32 = 0;
    while phase < 4 {
      pixel = 0;
      while pixel < 4096 {
        let mut count: i32 = COVERAGE_MASK[(pixel) as usize];
        if (pixel % 64) > 0 {
          count = count + COVERAGE_MASK[(pixel - 1) as usize];
        }
        if (pixel % 64) < 63 {
          count = count + COVERAGE_MASK[(pixel + 1) as usize];
        }
        if pixel >= 64 {
          count = count + COVERAGE_MASK[(pixel - 64) as usize];
        }
        if pixel < 4032 {
          count = count + COVERAGE_MASK[(pixel + 64) as usize];
        }
        let mut assigned: i32 = 0;
        if (phase == 0 || phase == 3) {
          if count == 5 {
            assigned = 1;
          }
        } else {
          if count > 0 {
            assigned = 1;
          }
        }
        PENDING_MASK[(pixel) as usize] = assigned;
        pixel = pixel + 1;
      }
      pixel = 0;
      while pixel < 4096 {
        COVERAGE_MASK[(pixel) as usize] = PENDING_MASK[(pixel) as usize];
        pixel = pixel + 1;
      }
      phase = phase + 1;
    }
    let mut y: i32 = 0;
    while y < 64 {
      let mut x: i32 = 0;
      let mut runs: i32 = 0;
      let mut prev: i32 = 0;
      let mut pixels: i32 = 0;
      while x < 64 {
        let mut value: i32 = COVERAGE_MASK[((y * 64) + x) as usize];
        if value > prev {
          runs = runs + 1;
        }
        pixels = pixels + value;
        prev = value;
        x = x + 1;
      }
      digest = mix(digest, ((65 * runs) + pixels));
      y = y + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
