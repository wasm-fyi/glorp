#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut ASK_AT: [i32; 256] = [0; 256];
static mut BID_AT: [i32; 256] = [0; 256];
static mut LIMIT_PRICE: [i32; 1536] = [0; 1536];
static mut QUANTITY: [i32; 1536] = [0; 1536];
static mut SIDE: [i32; 1536] = [0; 1536];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(ASK_AT).cast::<i32>(), 0, 256);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BID_AT).cast::<i32>(), 0, 256);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut auction: i32 = 0;
  while auction < 32 {
    reset_working_set();
    let mut price: i32 = 256;
    let mut order: i32 = 0;
    let mut total_buy: i32 = 0;
    while order < 1536 {
      let mut direction: i32 = (((order * 37) + ((order / 17) * 31)) + (auction * 41)) % 2;
      let mut price: i32 = 60 + ((((order * 59) + (((order / 37) * auction) * 73)) + (auction * 19)) % 137);
      let mut shares: i32 = 1 + ((((order * 71) + (auction * 31)) + ((order / 13) * 37)) % 105);
      LIMIT_PRICE[(order) as usize] = price;
      QUANTITY[(order) as usize] = shares;
      SIDE[(order) as usize] = direction;
      if direction == 0 {
        ASK_AT[(price) as usize] = ASK_AT[(price) as usize] + shares;
      } else {
        BID_AT[(price) as usize] = BID_AT[(price) as usize] + shares;
        total_buy = total_buy + shares;
      }
      order = order + 1;
    }
    price = 0;
    let mut open_sell: i32 = 0;
    let mut open_buy: i32 = total_buy;
    let mut best_count: i32 = 0;
    let mut imbalance: i32 = 1000000;
    let mut proximity: i32 = 1000000;
    let mut clearing: i32 = 0;
    while price < 256 {
      open_sell = open_sell + ASK_AT[(price) as usize];
      let mut count: i32 = open_sell;
      if open_buy < count {
        count = open_buy;
      }
      let mut diff: i32 = open_buy - open_sell;
      if diff < 0 {
        diff = 0 - diff;
      }
      let mut distance: i32 = price - (119 + (auction % 16));
      if distance < 0 {
        distance = 0 - distance;
      }
      if (count > best_count || (count == best_count && diff < imbalance) || (count == best_count && diff == imbalance && distance < proximity)) {
        best_count = count;
        imbalance = diff;
        proximity = distance;
        clearing = price;
      }
      open_buy = open_buy - BID_AT[(price) as usize];
      price = price + 1;
    }
    digest = mix(digest, clearing);
    digest = mix(digest, best_count);
    let mut remaining_buy: i32 = best_count;
    let mut remaining_sell: i32 = best_count;
    order = 0;
    while order < 1536 {
      let mut filled: i32 = 0;
      let mut shares: i32 = QUANTITY[(order) as usize];
      if (SIDE[(order) as usize] == 0 && LIMIT_PRICE[(order) as usize] <= clearing) {
        filled = remaining_sell;
        if shares < filled {
          filled = shares;
        }
        remaining_sell = remaining_sell - filled;
      }
      if (SIDE[(order) as usize] == 1 && LIMIT_PRICE[(order) as usize] >= clearing) {
        filled = remaining_buy;
        if shares < filled {
          filled = shares;
        }
        remaining_buy = remaining_buy - filled;
      }
      if filled > 0 {
        digest = mix(digest, order);
        digest = mix(digest, filled);
      }
      order = order + 1;
    }
    auction = auction + 1;
  }
  return digest;
}
