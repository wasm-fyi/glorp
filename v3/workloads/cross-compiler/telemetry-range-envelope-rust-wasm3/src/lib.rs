#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut FLOOR_TREE: [i32; 4096] = [0; 4096];
static mut CEIL_TREE: [i32; 4096] = [0; 4096];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut station: i32 = 0;
  while station < 28 {
    let mut pos: i32 = 0;
    while pos < 2048 {
      let mut value: i32 = (((pos * 113) + ((pos / 31) * 73)) + (station * 19)) % 2048;
      FLOOR_TREE[(pos + 2048) as usize] = value;
      CEIL_TREE[(pos + 2048) as usize] = value;
      pos = pos + 1;
    }
    pos = 2047;
    while pos > 0 {
      let mut lo: i32 = FLOOR_TREE[(2 * pos) as usize];
      let mut hi: i32 = CEIL_TREE[(2 * pos) as usize];
      if FLOOR_TREE[((2 * pos) + 1) as usize] < lo {
        lo = FLOOR_TREE[((2 * pos) + 1) as usize];
      }
      if CEIL_TREE[((2 * pos) + 1) as usize] > hi {
        hi = CEIL_TREE[((2 * pos) + 1) as usize];
      }
      FLOOR_TREE[(pos) as usize] = lo;
      CEIL_TREE[(pos) as usize] = hi;
      pos = pos - 1;
    }
    let mut operation: i32 = 0;
    while operation < 4096 {
      if (operation % 3) == 0 {
        pos = 2048 + (((operation * 73) + (station * 19)) % 2048);
        let mut value: i32 = (((operation * 29) + (station * 131)) + ((operation / 13) * 337)) % 2048;
        FLOOR_TREE[(pos) as usize] = value;
        CEIL_TREE[(pos) as usize] = value;
        pos = pos / 2;
        while pos > 0 {
          let mut lo: i32 = FLOOR_TREE[(2 * pos) as usize];
          let mut hi: i32 = CEIL_TREE[(2 * pos) as usize];
          if FLOOR_TREE[((2 * pos) + 1) as usize] < lo {
            lo = FLOOR_TREE[((2 * pos) + 1) as usize];
          }
          if CEIL_TREE[((2 * pos) + 1) as usize] > hi {
            hi = CEIL_TREE[((2 * pos) + 1) as usize];
          }
          FLOOR_TREE[(pos) as usize] = lo;
          CEIL_TREE[(pos) as usize] = hi;
          pos = pos / 2;
        }
      } else {
        let mut left: i32 = (((operation * 79) + (station * 89)) + ((operation / 17) * 189)) % 1976;
        let mut right: i32 = (left + 2) + (((operation * 13) + (station * 17)) % 71);
        left = left + 2048;
        right = right + 2048;
        let mut low: i32 = 2048;
        let mut high: i32 = 0;
        while left < right {
          if (left % 2) == 1 {
            if FLOOR_TREE[(left) as usize] < low {
              low = FLOOR_TREE[(left) as usize];
            }
            if CEIL_TREE[(left) as usize] > high {
              high = CEIL_TREE[(left) as usize];
            }
            left = left + 1;
          }
          if (right % 2) == 1 {
            right = right - 1;
            if FLOOR_TREE[(right) as usize] < low {
              low = FLOOR_TREE[(right) as usize];
            }
            if CEIL_TREE[(right) as usize] > high {
              high = CEIL_TREE[(right) as usize];
            }
          }
          left = left / 2;
          right = right / 2;
        }
        digest = mix(digest, high);
        digest = mix(digest, low);
      }
      operation = operation + 1;
    }
    station = station + 1;
  }
  return digest;
}
