#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut ENERGY: [i32; 192] = [0; 192];
static mut PRICE: [i32; 193] = [0; 193];
static mut CHEAPER: [i32; 193] = [0; 193];
static mut STATION_STACK: [i32; 193] = [0; 193];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut route: i32 = 0;
  while route < 32 {
    let mut i: i32 = 0;
    let mut capacity: i32 = 30 + (route % 11);
    while i < 192 {
      ENERGY[(i) as usize] = 2 + ((((i * 17) + (route * 11)) + ((i / 9) * 23)) % 13);
      PRICE[(i) as usize] = 3 + ((((i * 31) + (route * 23)) + ((i / 11) * 17)) % 113);
      i = i + 1;
    }
    PRICE[(192) as usize] = 0;
    STATION_STACK[(0) as usize] = 192;
    let mut used: i32 = 1;
    i = 192;
    while i > 0 {
      i = i - 1;
      let mut dropping: i32 = 1;
      while (used > 0 && dropping > 0) {
        let mut ahead: i32 = STATION_STACK[(used - 1) as usize];
        if PRICE[(ahead) as usize] >= PRICE[(i) as usize] {
          used = used - 1;
        } else {
          dropping = 0;
        }
      }
      CHEAPER[(i) as usize] = STATION_STACK[(used - 1) as usize];
      STATION_STACK[(used) as usize] = i;
      used = used + 1;
    }
    let mut stored: i32 = 0;
    let mut expense: i32 = 0;
    i = 0;
    while i < 192 {
      let mut desired: i32 = 0;
      let mut j: i32 = i;
      while (j < CHEAPER[(i) as usize] && desired < capacity) {
        desired = desired + ENERGY[(j) as usize];
        j = j + 1;
      }
      if desired > capacity {
        desired = capacity;
      }
      if desired > stored {
        expense = expense + ((desired - stored) * PRICE[(i) as usize]);
        stored = desired;
      }
      stored = stored - ENERGY[(i) as usize];
      i = i + 1;
    }
    digest = mix(digest, expense);
    route = route + 1;
  }
  return digest;
}
