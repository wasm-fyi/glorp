#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut TEXELS: [i32; 4096] = [0; 4096];
static mut MIP_ONE: [i32; 1024] = [0; 1024];
static mut MIP_TWO: [i32; 256] = [0; 256];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut mip_case: i32 = 0;
  while mip_case < 28 {
    let mut pos: i32 = 0;
    while pos < 4096 {
      let mut x: i32 = pos % 64;
      let mut y: i32 = pos / 64;
      TEXELS[(pos) as usize] = ((((x * 73) + (y * 43)) + (mip_case * 29)) + (((x / 9) * (y / 5)) * 67)) % 256;
      pos = pos + 1;
    }
    pos = 0;
    while pos < 1024 {
      let mut base: i32 = ((pos / 32) * 128) + ((pos % 32) * 2);
      MIP_ONE[(pos) as usize] = ((((TEXELS[(base) as usize] + TEXELS[(base + 1) as usize]) + TEXELS[(base + 64) as usize]) + TEXELS[(base + 65) as usize]) + 2) / 4;
      pos = pos + 1;
    }
    pos = 0;
    while pos < 256 {
      let mut base: i32 = ((pos / 16) * 64) + ((pos % 16) * 2);
      MIP_TWO[(pos) as usize] = ((((MIP_ONE[(base) as usize] + MIP_ONE[(base + 1) as usize]) + MIP_ONE[(base + 32) as usize]) + MIP_ONE[(base + 33) as usize]) + 2) / 4;
      pos = pos + 1;
    }
    let mut sample: i32 = 0;
    while sample < 8192 {
      let mut x_fp: i32 = (((sample * (97 + (mip_case % 11))) + ((sample / 37) * 71)) + (mip_case * 19)) % 4096;
      let mut y_fp: i32 = (((sample * (59 + (mip_case % 17))) + ((sample / 23) * 131)) + (mip_case * 37)) % 4096;
      let mut level: i32 = (((sample * 13) + (mip_case * 7)) + ((sample / 89) * 31)) % 3;
      let mut band: i32 = 64;
      if level == 1 {
        band = 32;
      } else if level == 2 {
        band = 16;
      }
      let mut scale: i32 = 64 / band;
      x_fp = x_fp / scale;
      y_fp = y_fp / scale;
      let mut x: i32 = x_fp / 64;
      let mut y: i32 = y_fp / 64;
      let mut xf: i32 = x_fp % 64;
      let mut yf: i32 = y_fp % 64;
      let mut r: i32 = (x + 1) % band;
      let mut b: i32 = (y + 1) % band;
      let mut a00: i32 = 0;
      let mut a01: i32 = 0;
      let mut a10: i32 = 0;
      let mut a11: i32 = 0;
      if level == 0 {
        a00 = TEXELS[((y * band) + x) as usize];
        a01 = TEXELS[((y * band) + r) as usize];
        a10 = TEXELS[((b * band) + x) as usize];
        a11 = TEXELS[((b * band) + r) as usize];
      } else if level == 1 {
        a00 = MIP_ONE[((y * band) + x) as usize];
        a01 = MIP_ONE[((y * band) + r) as usize];
        a10 = MIP_ONE[((b * band) + x) as usize];
        a11 = MIP_ONE[((b * band) + r) as usize];
      } else {
        a00 = MIP_TWO[((y * band) + x) as usize];
        a01 = MIP_TWO[((y * band) + r) as usize];
        a10 = MIP_TWO[((b * band) + x) as usize];
        a11 = MIP_TWO[((b * band) + r) as usize];
      }
      let mut top: i32 = (a00 * (64 - xf)) + (a01 * xf);
      let mut bottom: i32 = (a10 * (64 - xf)) + (a11 * xf);
      let mut value: i32 = (((top * (64 - yf)) + (bottom * yf)) + 2048) / 4096;
      digest = mix(digest, value);
      sample = sample + 1;
    }
    mip_case = mip_case + 1;
  }
  return digest;
}
