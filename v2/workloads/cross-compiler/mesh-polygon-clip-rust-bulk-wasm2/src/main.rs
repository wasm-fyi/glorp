#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut X_POINTS: [i32; 12] = [0; 12];
static mut Y_POINTS: [i32; 12] = [0; 12];
static mut NEXT_X: [i32; 12] = [0; 12];
static mut NEXT_Y: [i32; 12] = [0; 12];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut tile: i32 = 0;
  while tile < 28 {
    let mut triangle: i32 = 0;
    while triangle < 576 {
      let mut i: i32 = 0;
      while i < 3 {
        X_POINTS[(i) as usize] = ((((triangle * 173) + (((triangle / 17) * i) * 31)) + (tile * 13)) + (i * 137)) % 384;
        Y_POINTS[(i) as usize] = ((((triangle * 131) + (((triangle / 19) * i) * 17)) + (tile * 43)) + (i * 163)) % 384;
        i = i + 1;
      }
      let mut count: i32 = 3;
      let mut boundary: i32 = 0;
      while (boundary < 4 && count > 0) {
        let mut clips: i32 = 0;
        let mut axis: i32 = boundary % 2;
        let mut cutoff: i32 = 64;
        let mut direction: i32 = 1;
        if boundary > 1 {
          cutoff = 320;
          direction = (-1);
        }
        i = 0;
        while i < count {
          let mut prior: i32 = ((i + count) - 1) % count;
          let mut a: i32 = X_POINTS[(prior) as usize];
          let mut b: i32 = X_POINTS[(i) as usize];
          let mut av: i32 = Y_POINTS[(prior) as usize];
          let mut bv: i32 = Y_POINTS[(i) as usize];
          if axis == 1 {
            a = Y_POINTS[(prior) as usize];
            b = Y_POINTS[(i) as usize];
            av = X_POINTS[(prior) as usize];
            bv = X_POINTS[(i) as usize];
          }
          let mut low: i32 = (a - cutoff) * direction;
          let mut high: i32 = (b - cutoff) * direction;
          if ((low < 0 && high >= 0) || (low >= 0 && high < 0)) {
            let mut other: i32 = av + (((bv - av) * (cutoff - a)) / (b - a));
            if axis == 0 {
              NEXT_X[(clips) as usize] = cutoff;
              NEXT_Y[(clips) as usize] = other;
            } else {
              NEXT_X[(clips) as usize] = other;
              NEXT_Y[(clips) as usize] = cutoff;
            }
            clips = clips + 1;
          }
          if high >= 0 {
            NEXT_X[(clips) as usize] = X_POINTS[(i) as usize];
            NEXT_Y[(clips) as usize] = Y_POINTS[(i) as usize];
            clips = clips + 1;
          }
          i = i + 1;
        }
        core::ptr::copy_nonoverlapping((&raw const NEXT_X).cast::<u8>(), (&raw mut X_POINTS).cast::<u8>(), (clips * 4) as usize);
        core::ptr::copy_nonoverlapping((&raw const NEXT_Y).cast::<u8>(), (&raw mut Y_POINTS).cast::<u8>(), (clips * 4) as usize);
        i = clips;
        count = clips;
        boundary = boundary + 1;
      }
      let mut signed_area: i32 = 0;
      i = 0;
      while i < count {
        let mut next_point: i32 = (i + 1) % count;
        signed_area = (signed_area + (X_POINTS[(i) as usize] * Y_POINTS[(next_point) as usize])) - (X_POINTS[(next_point) as usize] * Y_POINTS[(i) as usize]);
        i = i + 1;
      }
      if signed_area < 0 {
        signed_area = 0 - signed_area;
      }
      digest = mix(digest, count);
      digest = mix(digest, signed_area);
      triangle = triangle + 1;
    }
    tile = tile + 1;
  }
  return digest;
}
