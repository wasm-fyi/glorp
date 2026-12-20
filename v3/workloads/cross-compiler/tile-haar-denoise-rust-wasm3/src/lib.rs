#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut IMAGE: [i32; 4096] = [0; 4096];
static mut LIFTING: [i32; 64] = [0; 64];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut tile: i32 = 0;
  while tile < 28 {
    let mut pos: i32 = 0;
    while pos < 4096 {
      let mut y: i32 = pos / 64;
      let mut x: i32 = pos % 64;
      IMAGE[(pos) as usize] = (((((x * 13) + (y * 17)) + (((x / 9) * (y / 13)) * 71)) + (tile * 19)) % 257) + ((((x * y) * 31) + tile) % 23);
      pos = pos + 1;
    }
    let mut span: i32 = 64;
    while span > 8 {
      let mut axis: i32 = 0;
      while axis < 2 {
        let mut scan: i32 = 0;
        while scan < span {
          let mut starting: i32 = scan * 64;
          let mut stride: i32 = 1;
          if axis == 1 {
            starting = scan;
            stride = 64;
          }
          let mut pair: i32 = 0;
          let mut half: i32 = span / 2;
          while pair < half {
            let mut p: i32 = starting + ((pair * 2) * stride);
            let mut a: i32 = IMAGE[(p) as usize];
            let mut d: i32 = IMAGE[(p + stride) as usize] - a;
            LIFTING[(pair) as usize] = a + (d / 2);
            LIFTING[(pair + half) as usize] = d;
            pair = pair + 1;
          }
          let mut pixel: i32 = 0;
          while pixel < span {
            IMAGE[(starting + (pixel * stride)) as usize] = LIFTING[(pixel) as usize];
            pixel = pixel + 1;
          }
          scan = scan + 1;
        }
        axis = axis + 1;
      }
      span = span / 2;
    }
    pos = 0;
    while pos < 4096 {
      if ((pos / 64) >= 8 || (pos % 64) >= 8) {
        let mut detail: i32 = IMAGE[(pos) as usize];
        if (detail > (-13) && detail < 13) {
          IMAGE[(pos) as usize] = 0;
        }
      }
      pos = pos + 1;
    }
    span = 16;
    while span <= 64 {
      let mut axis: i32 = 0;
      while axis < 2 {
        let mut scan: i32 = 0;
        while scan < span {
          let mut starting: i32 = scan;
          let mut stride: i32 = 64;
          if axis == 1 {
            starting = scan * 64;
            stride = 1;
          }
          let mut pair: i32 = 0;
          let mut half: i32 = span / 2;
          while pair < half {
            let mut avg: i32 = IMAGE[(starting + (pair * stride)) as usize];
            let mut d: i32 = IMAGE[(starting + ((pair + half) * stride)) as usize];
            let mut a: i32 = avg - (d / 2);
            LIFTING[(2 * pair) as usize] = a;
            LIFTING[((2 * pair) + 1) as usize] = a + d;
            pair = pair + 1;
          }
          let mut pixel: i32 = 0;
          while pixel < span {
            IMAGE[(starting + (pixel * stride)) as usize] = LIFTING[(pixel) as usize];
            pixel = pixel + 1;
          }
          scan = scan + 1;
        }
        axis = axis + 1;
      }
      span = span * 2;
    }
    pos = 0;
    while pos < 4096 {
      digest = mix(digest, (IMAGE[(pos) as usize] + 1024));
      pos = pos + 1;
    }
    tile = tile + 1;
  }
  return digest;
}
