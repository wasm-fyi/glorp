#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut LIST_HEAD: [i32; 128] = [0; 128];
static mut LIST_NEXT: [i32; 1025] = [0; 1025];
static mut LATENCY: [i32; 1025] = [0; 1025];
static mut ENERGY: [i32; 1025] = [0; 1025];
static mut MIN_ENERGY: [i32; 128] = [0; 128];
static mut ACCEPTED: [i32; 1025] = [0; 1025];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scenario: i32 = 0;
  while scenario < 38 {
    core::ptr::write_bytes((&raw mut LIST_HEAD).cast::<u8>(), 0, (128 * 4) as usize);
    let mut price: i32 = 0;
    while price < 128 {
      MIN_ENERGY[(price) as usize] = 256;
      price = price + 1;
    }
    let mut item: i32 = 1;
    while item <= 1024 {
      price = (((item * 47) + ((item / 19) * 31)) + (scenario * 53)) % 128;
      LATENCY[(item) as usize] = (((item * 13) + ((item / 29) * 17)) + (scenario * 79)) % 128;
      ENERGY[(item) as usize] = (((item * 37) + ((item / 11) * 13)) + (scenario * 43)) % 256;
      LIST_NEXT[(item) as usize] = LIST_HEAD[(price) as usize];
      LIST_HEAD[(price) as usize] = item;
      ACCEPTED[(item) as usize] = 0;
      item = item + 1;
    }
    price = 0;
    while price < 128 {
      item = LIST_HEAD[(price) as usize];
      while item > 0 {
        let mut delay: i32 = LATENCY[(item) as usize];
        let mut watts: i32 = ENERGY[(item) as usize];
        let mut can_take: i32 = 1;
        let mut delay_cut: i32 = 0;
        while delay_cut <= delay {
          if MIN_ENERGY[(delay_cut) as usize] <= watts {
            can_take = 0;
          }
          delay_cut = delay_cut + 1;
        }
        let mut neighbor: i32 = LIST_HEAD[(price) as usize];
        while (neighbor > 0 && can_take > 0) {
          let mut friend_delay: i32 = LATENCY[(neighbor) as usize];
          let mut friend_watts: i32 = ENERGY[(neighbor) as usize];
          if (friend_delay <= delay && friend_watts <= watts) {
            if (friend_delay < delay || friend_watts < watts) {
              can_take = 0;
            }
          }
          neighbor = LIST_NEXT[(neighbor) as usize];
        }
        ACCEPTED[(item) as usize] = can_take;
        item = LIST_NEXT[(item) as usize];
      }
      item = LIST_HEAD[(price) as usize];
      while item > 0 {
        let mut delay: i32 = LATENCY[(item) as usize];
        let mut watts: i32 = ENERGY[(item) as usize];
        if watts < MIN_ENERGY[(delay) as usize] {
          MIN_ENERGY[(delay) as usize] = watts;
        }
        item = LIST_NEXT[(item) as usize];
      }
      price = price + 1;
    }
    item = 1;
    while item <= 1024 {
      if ACCEPTED[(item) as usize] == 1 {
        digest = mix(digest, item);
        digest = mix(digest, ((LATENCY[(item) as usize] * 256) + ENERGY[(item) as usize]));
      }
      item = item + 1;
    }
    digest = mix(digest, scenario);
    scenario = scenario + 1;
  }
  return digest;
}
