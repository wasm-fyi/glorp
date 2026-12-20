#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut HEAD_AT: [i32; 256] = [0; 256];
static mut NEXT_BOX: [i32; 1025] = [0; 1025];
static mut RIGHT_EDGE: [i32; 1025] = [0; 1025];
static mut TOP_EDGE: [i32; 1025] = [0; 1025];
static mut BOTTOM_EDGE: [i32; 1025] = [0; 1025];
static mut ACTIVE_BOX: [i32; 1025] = [0; 1025];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(HEAD_AT).cast::<i32>(), 0, 256);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Counts intersecting service zones in building plans with bucketed start events and an active box_id set.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut floor_id: i32 = 0;
  while floor_id < 24 {
    reset_working_set();
    let mut x: i32 = 256;
    let mut box_id: i32 = 1;
    while box_id <= 1024 {
      x = (((box_id * 37) + (floor_id * 43)) + ((box_id / 13) * 17)) % 256;
      let mut y: i32 = (((box_id * 79) + (floor_id * 11)) + ((box_id % 17) * 7)) % 512;
      RIGHT_EDGE[(box_id) as usize] = (x + 2) + (((box_id * 13) + floor_id) % 35);
      BOTTOM_EDGE[(box_id) as usize] = y;
      TOP_EDGE[(box_id) as usize] = (y + 2) + (((box_id * 11) + (floor_id * 17)) % 50);
      NEXT_BOX[(box_id) as usize] = HEAD_AT[(x) as usize];
      HEAD_AT[(x) as usize] = box_id;
      box_id = box_id + 1;
    }
    let mut active_count: i32 = 0;
    x = 0;
    while x < 256 {
      let mut old: i32 = 0;
      let mut kept: i32 = 0;
      while old < active_count {
        box_id = ACTIVE_BOX[(old) as usize];
        if RIGHT_EDGE[(box_id) as usize] > x {
          ACTIVE_BOX[(kept) as usize] = box_id;
          kept = kept + 1;
        }
        old = old + 1;
      }
      active_count = kept;
      box_id = HEAD_AT[(x) as usize];
      while box_id > 0 {
        let mut overlaps: i32 = 0;
        let mut covered: i32 = 0;
        let mut i: i32 = 0;
        while i < active_count {
          let mut other: i32 = ACTIVE_BOX[(i) as usize];
          let mut y_lo: i32 = BOTTOM_EDGE[(box_id) as usize];
          let mut y_hi: i32 = TOP_EDGE[(box_id) as usize];
          if BOTTOM_EDGE[(other) as usize] > y_lo {
            y_lo = BOTTOM_EDGE[(other) as usize];
          }
          if TOP_EDGE[(other) as usize] < y_hi {
            y_hi = TOP_EDGE[(other) as usize];
          }
          if y_lo < y_hi {
            overlaps = overlaps + 1;
            let mut right: i32 = RIGHT_EDGE[(box_id) as usize];
            if RIGHT_EDGE[(other) as usize] < right {
              right = RIGHT_EDGE[(other) as usize];
            }
            covered = covered + ((right - x) * (y_hi - y_lo));
          }
          i = i + 1;
        }
        digest = mix(digest, overlaps);
        digest = mix(digest, covered);
        ACTIVE_BOX[(active_count) as usize] = box_id;
        active_count = active_count + 1;
        box_id = NEXT_BOX[(box_id) as usize];
      }
      x = x + 1;
    }
    floor_id = floor_id + 1;
  }
  return digest;
}
