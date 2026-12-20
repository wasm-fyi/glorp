#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut GROUND: [i32; 3072] = [0; 3072];
static mut EXPOSED: [i32; 3072] = [0; 3072];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut latitude: i32 = 0;
  while latitude < 24 {
    core::ptr::write_bytes((&raw mut EXPOSED).cast::<u8>(), 0, (3072 * 4) as usize);
    let mut pos: i32 = 0;
    while pos < 3072 {
      let mut x: i32 = pos % 64;
      let mut y: i32 = pos / 64;
      GROUND[(pos) as usize] = (45 + (((((x / 5) * (y / 7)) * 19) + (latitude * 53)) % 173)) + ((((x * 31) + (y * 13)) + (latitude * 37)) % 57);
      pos = pos + 1;
    }
    let mut direction: i32 = 0;
    while direction < 4 {
      let mut slope: i32 = 3 + (((direction * 13) + (latitude * 19)) % 27);
      let mut lines: i32 = 48;
      let mut steps: i32 = 64;
      if direction > 1 {
        lines = 64;
        steps = 48;
      }
      let mut line_id: i32 = 0;
      while line_id < lines {
        let mut step_id: i32 = 0;
        let mut skyline: i32 = 0;
        while step_id < steps {
          pos = (line_id * 64) + step_id;
          if direction == 1 {
            pos = ((line_id * 64) + 63) - step_id;
          } else if direction == 2 {
            pos = (64 * step_id) + line_id;
          } else if direction == 3 {
            pos = (64 * (47 - step_id)) + line_id;
          }
          let mut projection: i32 = (GROUND[(pos) as usize] * 16) + (slope * step_id);
          if projection >= skyline {
            EXPOSED[(pos) as usize] = (EXPOSED[(pos) as usize] + 20) + slope;
            skyline = projection;
          }
          step_id = step_id + 1;
        }
        line_id = line_id + 1;
      }
      direction = direction + 1;
    }
    pos = 0;
    while pos < 3072 {
      digest = mix(digest, EXPOSED[(pos) as usize]);
      pos = pos + 1;
    }
    latitude = latitude + 1;
  }
  return digest;
}
