#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut OPTIMAL: [i32; 769] = [0; 769];
static mut PENDING_COST: [i32; 769] = [0; 769];
static mut PICKS: [i32; 3845] = [0; 3845];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut center: i32 = 0;
  while center < 28 {
    let mut demand: i32 = 0;
    while demand <= 768 {
      OPTIMAL[(demand) as usize] = 999999;
      demand = demand + 1;
    }
    OPTIMAL[(0) as usize] = 0;
    let mut pack_kind: i32 = 0;
    while pack_kind < 5 {
      let mut units: i32 = 11 + (((pack_kind * 23) + (center * 7)) % 43);
      let mut postage: i32 = (units * (4 + pack_kind)) + (((center * 31) + (pack_kind * 19)) % 53);
      let mut stock: i32 = 6 + (((center * 17) + (pack_kind * 23)) % 12);
      demand = 0;
      while demand <= 768 {
        let mut count: i32 = 0;
        let mut balance: i32 = demand;
        let mut best: i32 = 999999;
        let mut best_count: i32 = 0;
        while (balance >= 0 && count <= stock) {
          let mut proposed: i32 = OPTIMAL[(balance) as usize] + (count * postage);
          if proposed < best {
            best = proposed;
            best_count = count;
          }
          balance = balance - units;
          count = count + 1;
        }
        PENDING_COST[(demand) as usize] = best;
        PICKS[((pack_kind * 769) + demand) as usize] = best_count;
        demand = demand + 1;
      }
      demand = 0;
      while demand <= 768 {
        OPTIMAL[(demand) as usize] = PENDING_COST[(demand) as usize];
        demand = demand + 1;
      }
      pack_kind = pack_kind + 1;
    }
    let mut index: i32 = 0;
    while index < 80 {
      demand = 60 + (((index * 17) + (center * 13)) % 654);
      let mut candidate: i32 = demand;
      let mut chosen: i32 = demand;
      let mut min_cost: i32 = 999999;
      while candidate <= (demand + 24) {
        let mut fee: i32 = OPTIMAL[(candidate) as usize] + (13 * (candidate - demand));
        if fee < min_cost {
          min_cost = fee;
          chosen = candidate;
        }
        candidate = candidate + 1;
      }
      digest = mix(digest, min_cost);
      digest = mix(digest, chosen);
      if min_cost < 999999 {
        pack_kind = 5;
        while pack_kind > 0 {
          pack_kind = pack_kind - 1;
          let mut count: i32 = PICKS[((pack_kind * 769) + chosen) as usize];
          digest = mix(digest, count);
          let mut units: i32 = 11 + (((pack_kind * 23) + (center * 7)) % 43);
          chosen = chosen - (count * units);
        }
      }
      index = index + 1;
    }
    center = center + 1;
  }
  return digest;
}
