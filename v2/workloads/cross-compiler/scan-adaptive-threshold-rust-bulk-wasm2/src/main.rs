#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut SUMMED: [i32; 6305] = [0; 6305];
static mut SQUARED: [i32; 6305] = [0; 6305];
static mut SAMPLED: [i32; 6144] = [0; 6144];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scan_id: i32 = 0;
  while scan_id < 32 {
    core::ptr::write_bytes((&raw mut SUMMED).cast::<u8>(), 0, (97 * 4) as usize);
    core::ptr::write_bytes((&raw mut SQUARED).cast::<u8>(), 0, (97 * 4) as usize);
    let mut x: i32 = 97;
    let mut y: i32 = 0;
    while y < 64 {
      let mut row_sum: i32 = 0;
      let mut row_square: i32 = 0;
      SUMMED[((y + 1) * 97) as usize] = 0;
      SQUARED[((y + 1) * 97) as usize] = 0;
      x = 0;
      while x < 96 {
        let mut pixel: i32 = 126 + ((((x * 13) + (19 * (y / 11))) + (7 * scan_id)) % 113);
        if (((x + (y * 7)) + ((scan_id / 2) * 13)) % 31) < 8 {
          pixel = (pixel / 3) + ((x * y) % 19);
        }
        SAMPLED[((y * 96) + x) as usize] = pixel;
        row_sum = row_sum + pixel;
        row_square = row_square + (pixel * pixel);
        SUMMED[((((y + 1) * 97) + x) + 1) as usize] = row_sum + SUMMED[(((y * 97) + x) + 1) as usize];
        SQUARED[((((y + 1) * 97) + x) + 1) as usize] = row_square + SQUARED[(((y * 97) + x) + 1) as usize];
        x = x + 1;
      }
      y = y + 1;
    }
    y = 0;
    while y < 64 {
      x = 0;
      let mut run: i32 = 0;
      while x < 96 {
        let mut left: i32 = 0;
        let mut right: i32 = 96;
        let mut top: i32 = 0;
        let mut bottom: i32 = 64;
        if x >= 5 {
          left = x - 5;
        }
        if x < 90 {
          right = x + 6;
        }
        if y >= 4 {
          top = y - 4;
        }
        if y < 59 {
          bottom = y + 5;
        }
        let mut area: i32 = (right - left) * (bottom - top);
        let mut ul: i32 = (top * 97) + left;
        let mut ur: i32 = (top * 97) + right;
        let mut ll: i32 = (bottom * 97) + left;
        let mut lr: i32 = (bottom * 97) + right;
        let mut local_sum: i32 = ((SUMMED[(lr) as usize] + SUMMED[(ul) as usize]) - SUMMED[(ur) as usize]) - SUMMED[(ll) as usize];
        let mut local_square: i32 = ((SQUARED[(lr) as usize] + SQUARED[(ul) as usize]) - SQUARED[(ur) as usize]) - SQUARED[(ll) as usize];
        let mut avg: i32 = local_sum / area;
        let mut spread: i32 = (local_square / area) - (avg * avg);
        let mut cut: i32 = avg - 9;
        if spread > 2600 {
          cut = avg - 18;
        }
        if SAMPLED[((y * 96) + x) as usize] < cut {
          run = run + 1;
        } else if run > 0 {
          digest = mix(digest, (((x - run) * 128) + run));
          run = 0;
        }
        x = x + 1;
      }
      if run > 0 {
        digest = mix(digest, (((96 - run) * 128) + run));
      }
      digest = mix(digest, (16384 + y));
      y = y + 1;
    }
    scan_id = scan_id + 1;
  }
  return digest;
}
