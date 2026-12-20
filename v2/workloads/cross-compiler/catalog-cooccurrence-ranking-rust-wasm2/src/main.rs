#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut COOCCURRENCE: [i32; 16384] = [0; 16384];
static mut BASKET: [i32; 12] = [0; 12];
static mut PRIORITY: [i32; 128] = [0; 128];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(COOCCURRENCE).cast::<i32>(), 0, 16384);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut period: i32 = 0;
  while period < 22 {
    reset_working_set();
    let mut pos: i32 = 16384;
    let mut transaction: i32 = 0;
    while transaction < 640 {
      let mut count: i32 = 4 + (((transaction * 19) + (period * 31)) % 9);
      let mut item: i32 = 0;
      while item < count {
        let mut family: i32 = (((transaction * 71) + ((transaction / 17) * 13)) + (period * 41)) % 16;
        BASKET[(item) as usize] = (family * 8) + ((((transaction * (7 + item)) + ((item / 3) * 13)) + (period * 19)) % 8);
        if (item % 4) == 0 {
          BASKET[(item) as usize] = (((transaction * 97) + (item * 71)) + (period * 19)) % 128;
        }
        item = item + 1;
      }
      item = 0;
      while item < count {
        let mut first: i32 = BASKET[(item) as usize];
        let mut next: i32 = item + 1;
        while next < count {
          let mut second: i32 = BASKET[(next) as usize];
          if first != second {
            pos = (first * 128) + second;
            COOCCURRENCE[(pos) as usize] = COOCCURRENCE[(pos) as usize] + 1;
            pos = (second * 128) + first;
            COOCCURRENCE[(pos) as usize] = COOCCURRENCE[(pos) as usize] + 1;
          }
          next = next + 1;
        }
        item = item + 1;
      }
      transaction = transaction + 1;
    }
    let mut sku: i32 = 0;
    while sku < 128 {
      let mut other: i32 = 0;
      while other < 128 {
        PRIORITY[(other) as usize] = COOCCURRENCE[((sku * 128) + other) as usize];
        other = other + 1;
      }
      let mut index: i32 = 0;
      while index < 6 {
        let mut selected: i32 = 0;
        other = 1;
        while other < 128 {
          if PRIORITY[(other) as usize] > PRIORITY[(selected) as usize] {
            selected = other;
          }
          other = other + 1;
        }
        digest = mix(digest, selected);
        digest = mix(digest, PRIORITY[(selected) as usize]);
        PRIORITY[(selected) as usize] = (-1);
        index = index + 1;
      }
      sku = sku + 1;
    }
    period = period + 1;
  }
  return digest;
}
