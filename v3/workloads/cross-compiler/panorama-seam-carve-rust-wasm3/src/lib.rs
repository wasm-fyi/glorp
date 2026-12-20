#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut PIXELS: [i32; 5120] = [0; 5120];
static mut COSTS: [i32; 5120] = [0; 5120];
static mut PARENTS: [i32; 5120] = [0; 5120];
static mut SEAM: [i32; 64] = [0; 64];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 8 {
    let mut y: i32 = 0;
    while y < 64 {
      let mut x: i32 = 0;
      while x < 80 {
        PIXELS[((y * 80) + x) as usize] = (((((x * x) + (y * 31)) + ((x * y) * 3)) + (((x / 11) * (y / 9)) * 17)) + (frame * (101 + x))) % 256;
        x = x + 1;
      }
      y = y + 1;
    }
    let mut width: i32 = 80;
    while width > 74 {
      y = 0;
      while y < 64 {
        let mut x: i32 = 0;
        while x < width {
          let mut p: i32 = (y * 80) + x;
          let mut l: i32 = p;
          let mut r: i32 = p;
          let mut u: i32 = p;
          let mut d: i32 = p;
          if x > 0 {
            l = p - 1;
          }
          if (x + 1) < width {
            r = p + 1;
          }
          if y > 0 {
            u = p - 80;
          }
          if y < 63 {
            d = p + 80;
          }
          let mut gx: i32 = PIXELS[(r) as usize] - PIXELS[(l) as usize];
          let mut gy: i32 = PIXELS[(d) as usize] - PIXELS[(u) as usize];
          let mut energy: i32 = (gx * gx) + (gy * gy);
          let mut parent: i32 = x;
          if y > 0 {
            if x > 0 {
              parent = x - 1;
            }
            if COSTS[(u) as usize] < COSTS[(((y * 80) - 80) + parent) as usize] {
              parent = x;
            }
            if (x + 1) < width {
              if COSTS[(u + 1) as usize] < COSTS[(((y * 80) - 80) + parent) as usize] {
                parent = x + 1;
              }
            }
            energy = energy + COSTS[(((y * 80) - 80) + parent) as usize];
          }
          COSTS[(p) as usize] = energy;
          PARENTS[(p) as usize] = parent;
          x = x + 1;
        }
        y = y + 1;
      }
      let mut best: i32 = 0;
      let mut candidate: i32 = 1;
      while candidate < width {
        if COSTS[(5040 + candidate) as usize] < COSTS[(5040 + best) as usize] {
          best = candidate;
        }
        candidate = candidate + 1;
      }
      digest = mix(digest, (COSTS[(5040 + best) as usize] % 16777213));
      y = 64;
      while y > 0 {
        y = y - 1;
        SEAM[(y) as usize] = best;
        best = PARENTS[((y * 80) + best) as usize];
      }
      y = 0;
      while y < 64 {
        let mut x: i32 = SEAM[(y) as usize];
        digest = mix(digest, x);
        while (x + 1) < width {
          PIXELS[((y * 80) + x) as usize] = PIXELS[(((y * 80) + x) + 1) as usize];
          x = x + 1;
        }
        y = y + 1;
      }
      width = width - 1;
    }
    y = 0;
    while y < 64 {
      let mut x: i32 = 0;
      while x < width {
        digest = mix(digest, PIXELS[((y * 80) + x) as usize]);
        x = x + 1;
      }
      y = y + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
