#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut HEADS: [i32; 1024] = [0; 1024];
static mut LINKS: [i32; 3072] = [0; 3072];
static mut SKU: [i32; 3072] = [0; 3072];
static mut PRICE: [i32; 3072] = [0; 3072];
static mut TOTALS: [i32; 96] = [0; 96];
static mut COUNTS: [i32; 96] = [0; 96];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(TOTALS).cast::<i32>(), 0, 96);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(COUNTS).cast::<i32>(), 0, 96);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut week: i32 = 0;
  while week < 18 {
    let mut i: i32 = 0;
    while i < 1024 {
      HEADS[(i) as usize] = (-1);
      i = i + 1;
    }
    reset_working_set();
    i = 96;
    i = 0;
    while i < 3072 {
      let mut key: i32 = (((i * 853) + ((i / 9) * 149)) + (week * 67)) % 2707;
      let mut slot: i32 = (key * 677) % 1024;
      SKU[(i) as usize] = key;
      PRICE[(i) as usize] = (((i * 557) + (week * 17)) % 1909) + 1;
      LINKS[(i) as usize] = HEADS[(slot) as usize];
      HEADS[(slot) as usize] = i;
      i = i + 1;
    }
    i = 0;
    while i < 8192 {
      let mut key: i32 = (((i * 619) + ((i / 21) * 411)) + (week * 107)) % 3019;
      let mut quantity: i32 = ((i * 17) % 23) + 1;
      let mut record: i32 = HEADS[((key * 677) % 1024) as usize];
      let mut region: i32 = (i / 63) % 12;
      while record >= 0 {
        if SKU[(record) as usize] == key {
          let mut group: i32 = (region * 8) + (((record * 11) + week) % 8);
          TOTALS[(group) as usize] = TOTALS[(group) as usize] + (PRICE[(record) as usize] * quantity);
          COUNTS[(group) as usize] = COUNTS[(group) as usize] + 1;
        }
        record = LINKS[(record) as usize];
      }
      i = i + 1;
    }
    i = 0;
    while i < 96 {
      digest = mix(digest, TOTALS[(i) as usize]);
      digest = mix(digest, COUNTS[(i) as usize]);
      i = i + 1;
    }
    week = week + 1;
  }
  return digest;
}
