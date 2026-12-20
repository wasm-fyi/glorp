#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut REQUIRED: [i32; 512] = [0; 512];
static mut STOCK: [i32; 512] = [0; 512];
static mut ORDERED: [i32; 512] = [0; 512];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut forecast: i32 = 0;
  while forecast < 40 {
    core::ptr::write_bytes((&raw mut ORDERED).cast::<u8>(), 0, (512 * 4) as usize);
    let mut item: i32 = 0;
    while item < 512 {
      REQUIRED[(item) as usize] = 0;
      if item > 463 {
        REQUIRED[(item) as usize] = 20 + (((item * 71) + (forecast * 31)) % 127);
      }
      STOCK[(item) as usize] = (((item * 31) + ((item / 19) * 17)) + (forecast * 43)) % 93;
      item = item + 1;
    }
    item = 512;
    while item > 0 {
      item = item - 1;
      let mut missing: i32 = REQUIRED[(item) as usize] - STOCK[(item) as usize];
      if missing > 0 {
        let mut lot: i32 = 3 + (((item * 13) + (forecast * 11)) % 41);
        let mut amount: i32 = (((missing + lot) - 1) / lot) * lot;
        ORDERED[(item) as usize] = amount % 1000003;
        if item > 0 {
          let mut requirement: i32 = 0;
          let mut count: i32 = 1 + (((item * 97) + (forecast * 31)) % 5);
          while requirement < count {
            let mut component_id: i32 = (((item * (17 + (requirement * 31))) + (forecast * 19)) + ((item / 11) * 7)) % item;
            let mut units: i32 = 1 + ((((item * 31) + (requirement * 7)) + forecast) % 5);
            let mut projected: i32 = REQUIRED[(component_id) as usize] + (amount * units);
            if projected > 8000000 {
              projected = 8000000;
            }
            REQUIRED[(component_id) as usize] = projected;
            requirement = requirement + 1;
          }
        }
      }
    }
    item = 0;
    while item < 512 {
      digest = mix(digest, ORDERED[(item) as usize]);
      item = item + 1;
    }
    forecast = forecast + 1;
  }
  return digest;
}
