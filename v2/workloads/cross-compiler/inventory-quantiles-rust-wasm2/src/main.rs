#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut BIN_COUNTS: [i32; 1025] = [0; 1025];
static mut INVENTORY: [i32; 3072] = [0; 3072];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BIN_COUNTS).cast::<i32>(), 0, 1025);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut region: i32 = 0;
  while region < 14 {
    reset_working_set();
    let mut pos: i32 = 1025;
    let mut item: i32 = 0;
    while item < 3072 {
      let mut price: i32 = 1 + ((((item * 23) + ((item / 11) * 69)) + (region * 7)) % 1024);
      INVENTORY[(item) as usize] = price;
      pos = price;
      while pos <= 1024 {
        BIN_COUNTS[(pos) as usize] = BIN_COUNTS[(pos) as usize] + 1;
        let mut step: i32 = 1;
        while ((pos / step) % 2) == 0 {
          step = step * 2;
        }
        pos = pos + step;
      }
      item = item + 1;
    }
    let mut order: i32 = 0;
    while order < 3072 {
      item = ((order * 19) + (region * 7)) % 3072;
      let mut old_price: i32 = INVENTORY[(item) as usize];
      let mut new_price: i32 = 1 + ((((old_price * 5) + ((order % 17) * 39)) + region) % 1024);
      INVENTORY[(item) as usize] = new_price;
      pos = old_price;
      while pos <= 1024 {
        BIN_COUNTS[(pos) as usize] = BIN_COUNTS[(pos) as usize] - 1;
        let mut step: i32 = 1;
        while ((pos / step) % 2) == 0 {
          step = step * 2;
        }
        pos = pos + step;
      }
      pos = new_price;
      while pos <= 1024 {
        BIN_COUNTS[(pos) as usize] = BIN_COUNTS[(pos) as usize] + 1;
        let mut step: i32 = 1;
        while ((pos / step) % 2) == 0 {
          step = step * 2;
        }
        pos = pos + step;
      }
      if (order % 13) == 0 {
        let mut target: i32 = 1 + (((order * 179) + (region * 7)) % 3072);
        let mut jump: i32 = 1024;
        pos = 0;
        while jump > 0 {
          let mut candidate: i32 = pos + jump;
          if candidate <= 1024 {
            if BIN_COUNTS[(candidate) as usize] < target {
              target = target - BIN_COUNTS[(candidate) as usize];
              pos = candidate;
            }
          }
          jump = jump / 2;
        }
        digest = mix(digest, (pos + 1));
      }
      order = order + 1;
    }
    region = region + 1;
  }
  return digest;
}
