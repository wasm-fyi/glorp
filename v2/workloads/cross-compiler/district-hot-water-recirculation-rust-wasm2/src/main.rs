#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut SUPPLY: [i32; 192] = [0; 192];
static mut RETURN_WATER: [i32; 192] = [0; 192];
static mut DEMAND: [i32; 192] = [0; 192];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(SUPPLY).cast::<i32>(), 0, 192);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(RETURN_WATER).cast::<i32>(), 0, 192);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut weather: i32 = 0;
  while weather < 30 {
    reset_working_set();
    let mut node: i32 = 0;
    node = 0;
    while node < 192 {
      SUPPLY[(node) as usize] = 520 + (((13 * node) + (31 * weather)) % 270);
      DEMAND[(node) as usize] = 8 + (((11 * node) + (5 * (weather / 3))) % 83);
      node = node + 1;
    }
    let mut sweep: i32 = 0;
    while sweep < 22 {
      node = 0;
      while node < 192 {
        let mut inlet: i32 = SUPPLY[((node + 191) % 192) as usize];
        let mut outlet: i32 = (((3 * SUPPLY[(node) as usize]) + inlet) + (4 * (780 - DEMAND[(node) as usize]))) / 8;
        RETURN_WATER[(node) as usize] = ((3 * outlet) + RETURN_WATER[((node + 1) % 192) as usize]) / 4;
        SUPPLY[(node) as usize] = outlet;
        node = node + 1;
      }
      sweep = sweep + 1;
    }
    node = 0;
    while node < 192 {
      digest = mix(digest, ((SUPPLY[(node) as usize] - RETURN_WATER[(node) as usize]) + 900));
      node = node + 1;
    }
    weather = weather + 1;
  }
  return digest;
}
