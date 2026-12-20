#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut PIXELS: [i32; 12288] = [0; 12288];
static mut GRADIENT: [i32; 12288] = [0; 12288];
static mut ORIENTATION: [i32; 12288] = [0; 12288];
static mut HISTOGRAM: [i32; 192] = [0; 192];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(HISTOGRAM).cast::<i32>(), 0, 192);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Sobel gradients, non-maximum suppression and orientation histograms.
unsafe fn absolute(x: i32) -> i32 {
  if x < 0 {
    return (-x);
  }
  return x;
}
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 14 {
    let mut i: i32 = 0;
    while i < 12288 {
      let mut x: i32 = i % 128;
      let mut y: i32 = i / 128;
      PIXELS[(i) as usize] = ((((x * x) + (y * 9)) + (frame * 21)) + (((x / 23) * (y / 14)) * 71)) % 256;
      GRADIENT[(i) as usize] = 0;
      i = i + 1;
    }
    reset_working_set();
    i = 192;
    let mut y: i32 = 1;
    while y < 95 {
      let mut x: i32 = 1;
      while x < 127 {
        let mut p: i32 = (y * 128) + x;
        let mut a: i32 = PIXELS[(p - 129) as usize];
        let mut b: i32 = PIXELS[(p - 128) as usize];
        let mut c: i32 = PIXELS[(p - 127) as usize];
        let mut d: i32 = PIXELS[(p - 1) as usize];
        let mut f: i32 = PIXELS[(p + 1) as usize];
        let mut g: i32 = PIXELS[(p + 127) as usize];
        let mut h: i32 = PIXELS[(p + 128) as usize];
        let mut j: i32 = PIXELS[(p + 129) as usize];
        let mut gx: i32 = ((((c + (2 * f)) + j) - a) - (2 * d)) - g;
        let mut gy: i32 = ((((g + (2 * h)) + j) - a) - (2 * b)) - c;
        let mut ax: i32 = absolute(gx);
        let mut ay: i32 = absolute(gy);
        let mut dir: i32 = 0;
        if (ay * 2) < ax {
          dir = 0;
        } else if (ax * 2) < ay {
          dir = 1;
        } else if (gx * gy) >= 0 {
          dir = 2;
        } else {
          dir = 3;
        }
        ORIENTATION[(p) as usize] = dir;
        GRADIENT[(p) as usize] = ax + ay;
        x = x + 1;
      }
      y = y + 1;
    }
    y = 1;
    while y < 95 {
      let mut x: i32 = 1;
      while x < 127 {
        let mut p: i32 = (y * 128) + x;
        let mut dir: i32 = ORIENTATION[(p) as usize];
        let mut offset: i32 = 1;
        if dir == 1 {
          offset = 128;
        } else if dir == 2 {
          offset = 129;
        } else if dir == 3 {
          offset = 127;
        }
        let mut weight: i32 = GRADIENT[(p) as usize];
        if (weight > GRADIENT[(p - offset) as usize] && weight >= GRADIENT[(p + offset) as usize]) {
          let mut bin: i32 = ((((y / 16) * 8) + (x / 16)) * 4) + dir;
          HISTOGRAM[(bin) as usize] = HISTOGRAM[(bin) as usize] + weight;
        }
        x = x + 1;
      }
      y = y + 1;
    }
    i = 0;
    while i < 192 {
      digest = mix(digest, HISTOGRAM[(i) as usize]);
      i = i + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
