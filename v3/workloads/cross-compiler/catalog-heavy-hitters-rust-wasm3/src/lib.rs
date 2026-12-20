#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut KEYS: [i32; 15] = [0; 15];
static mut SCORES: [i32; 15] = [0; 15];
static mut EXACT: [i32; 15] = [0; 15];
static mut ORDERS: [i32; 19200] = [0; 19200];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut market: i32 = 0;
  while market < 24 {
    let mut slot: i32 = 0;
    while slot < 15 {
      KEYS[(slot) as usize] = 0;
      SCORES[(slot) as usize] = 0;
      EXACT[(slot) as usize] = 0;
      slot = slot + 1;
    }
    let mut order: i32 = 0;
    while order < 19200 {
      let mut sku: i32 = (((order * 83) + ((order / 91) * 31)) + (market * 37)) % 8192;
      let mut channel: i32 = (((order * 31) + ((order / 41) * 9)) + (market * 11)) % 89;
      if channel < 35 {
        sku = ((market * 11) + ((channel % 3) * 79)) % 8192;
      } else if channel < 51 {
        sku = ((market * 13) + ((channel % 5) * 7)) % 8192;
      }
      ORDERS[(order) as usize] = sku;
      let mut vacancy: i32 = 15;
      let mut match_slot: i32 = 15;
      slot = 0;
      while slot < 15 {
        if (SCORES[(slot) as usize] == 0 && vacancy == 15) {
          vacancy = slot;
        }
        if (SCORES[(slot) as usize] > 0 && KEYS[(slot) as usize] == sku) {
          match_slot = slot;
        }
        slot = slot + 1;
      }
      if match_slot < 15 {
        SCORES[(match_slot) as usize] = SCORES[(match_slot) as usize] + 1;
      } else if vacancy < 15 {
        SCORES[(vacancy) as usize] = 1;
        KEYS[(vacancy) as usize] = sku;
      } else {
        slot = 0;
        while slot < 15 {
          SCORES[(slot) as usize] = SCORES[(slot) as usize] - 1;
          slot = slot + 1;
        }
      }
      order = order + 1;
    }
    order = 0;
    while order < 19200 {
      slot = 0;
      while slot < 15 {
        if (SCORES[(slot) as usize] > 0 && KEYS[(slot) as usize] == ORDERS[(order) as usize]) {
          EXACT[(slot) as usize] = EXACT[(slot) as usize] + 1;
        }
        slot = slot + 1;
      }
      order = order + 1;
    }
    let mut cutoff: i32 = 0;
    let mut emitted: i32 = 1;
    while emitted > 0 {
      let mut winner: i32 = 8192;
      let mut count: i32 = 0;
      slot = 0;
      while slot < 15 {
        if (EXACT[(slot) as usize] > 1200 && KEYS[(slot) as usize] >= cutoff && KEYS[(slot) as usize] < winner) {
          winner = KEYS[(slot) as usize];
          count = EXACT[(slot) as usize];
        }
        slot = slot + 1;
      }
      if winner < 8192 {
        digest = mix(digest, winner);
        digest = mix(digest, count);
        cutoff = winner + 1;
      } else {
        emitted = 0;
      }
    }
    digest = mix(digest, market);
    market = market + 1;
  }
  return digest;
}
