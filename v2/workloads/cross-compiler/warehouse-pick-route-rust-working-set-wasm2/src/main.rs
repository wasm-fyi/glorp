#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut COORDINATES_X: [i32; 88] = [0; 88];
static mut COORDINATES_Y: [i32; 88] = [0; 88];
static mut DISTANCE_MAP: [i32; 7744] = [0; 7744];
static mut ORDER_IDS: [i32; 88] = [0; 88];
static mut PICKED: [i32; 88] = [0; 88];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut wave: i32 = 0;
  while wave < 18 {
    core::ptr::write_bytes((&raw mut PICKED).cast::<u8>(), 0, (88 * 4) as usize);
    let mut item: i32 = 0;
    while item < 88 {
      COORDINATES_X[(item) as usize] = (((item * 31) + ((item / 9) * 71)) + (wave * 17)) % 171;
      COORDINATES_Y[(item) as usize] = (((item * 19) + ((item / 11) * 97)) + (wave * 31)) % 147;
      item = item + 1;
    }
    item = 0;
    while item < 88 {
      let mut other: i32 = 0;
      while other < 88 {
        let mut dx: i32 = COORDINATES_X[(item) as usize] - COORDINATES_X[(other) as usize];
        let mut dy: i32 = COORDINATES_Y[(item) as usize] - COORDINATES_Y[(other) as usize];
        if dx < 0 {
          dx = 0 - dx;
        }
        if dy < 0 {
          dy = 0 - dy;
        }
        DISTANCE_MAP[((item * 88) + other) as usize] = dx + dy;
        other = other + 1;
      }
      item = item + 1;
    }
    let mut current: i32 = 0;
    ORDER_IDS[(0) as usize] = current;
    PICKED[(current) as usize] = 1;
    let mut pos: i32 = 1;
    while pos < 88 {
      let mut selected: i32 = 0;
      let mut best: i32 = 1000;
      item = 0;
      while item < 88 {
        let mut distance: i32 = DISTANCE_MAP[((current * 88) + item) as usize];
        if (PICKED[(item) as usize] == 0 && distance < best) {
          selected = item;
          best = distance;
        }
        item = item + 1;
      }
      ORDER_IDS[(pos) as usize] = selected;
      PICKED[(selected) as usize] = 1;
      current = selected;
      pos = pos + 1;
    }
    let mut iteration: i32 = 0;
    let mut improving: i32 = 1;
    while (iteration < 64 && improving > 0) {
      improving = 0;
      let mut left: i32 = 0;
      while (left < 86 && improving == 0) {
        let mut a: i32 = ORDER_IDS[(left) as usize];
        let mut b: i32 = ORDER_IDS[(left + 1) as usize];
        let mut right: i32 = left + 2;
        while (right < 88 && improving == 0) {
          let mut c: i32 = ORDER_IDS[(right) as usize];
          let mut d: i32 = ORDER_IDS[((right + 1) % 88) as usize];
          let mut old_cost: i32 = DISTANCE_MAP[((a * 88) + b) as usize] + DISTANCE_MAP[((c * 88) + d) as usize];
          let mut new_cost: i32 = DISTANCE_MAP[((a * 88) + c) as usize] + DISTANCE_MAP[((b * 88) + d) as usize];
          if new_cost < old_cost {
            let mut lo: i32 = left + 1;
            let mut hi: i32 = right;
            while lo < hi {
              let mut swap: i32 = ORDER_IDS[(lo) as usize];
              ORDER_IDS[(lo) as usize] = ORDER_IDS[(hi) as usize];
              ORDER_IDS[(hi) as usize] = swap;
              lo = lo + 1;
              hi = hi - 1;
            }
            improving = 1;
          }
          right = right + 1;
        }
        left = left + 1;
      }
      iteration = iteration + 1;
    }
    pos = 0;
    let mut total: i32 = 0;
    while pos < 88 {
      let mut a: i32 = ORDER_IDS[(pos) as usize];
      let mut b: i32 = ORDER_IDS[((pos + 1) % 88) as usize];
      total = total + DISTANCE_MAP[((a * 88) + b) as usize];
      digest = mix(digest, a);
      pos = pos + 1;
    }
    digest = mix(digest, total);
    wave = wave + 1;
  }
  return digest;
}
