#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut TRANS: [i32; 24576] = [0; 24576];
static mut LINKS: [i32; 3072] = [0; 3072];
static mut LENGTHS: [i32; 3072] = [0; 3072];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(TRANS).cast::<i32>(), 0, 24576);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut document: i32 = 0;
  while document < 26 {
    reset_working_set();
    let mut i: i32 = 24576;
    LINKS[(1) as usize] = 0;
    LENGTHS[(1) as usize] = 0;
    let mut used: i32 = 2;
    let mut last: i32 = 1;
    let mut pos: i32 = 0;
    while pos < 1440 {
      let mut symbol: i32 = (((pos * 31) + ((pos / 13) * 19)) + (document * (pos % 37))) % 8;
      let mut fresh: i32 = used;
      used = used + 1;
      LENGTHS[(fresh) as usize] = LENGTHS[(last) as usize] + 1;
      let mut cursor: i32 = last;
      let mut updating: i32 = 1;
      while (cursor > 0 && updating > 0) {
        let mut edge: i32 = (8 * cursor) + symbol;
        if TRANS[(edge) as usize] == 0 {
          TRANS[(edge) as usize] = fresh;
          cursor = LINKS[(cursor) as usize];
        } else {
          updating = 0;
        }
      }
      if cursor == 0 {
        LINKS[(fresh) as usize] = 1;
      } else {
        let mut target: i32 = TRANS[((8 * cursor) + symbol) as usize];
        if (LENGTHS[(cursor) as usize] + 1) == LENGTHS[(target) as usize] {
          LINKS[(fresh) as usize] = target;
        } else {
          let mut copy: i32 = used;
          used = used + 1;
          LENGTHS[(copy) as usize] = LENGTHS[(cursor) as usize] + 1;
          LINKS[(copy) as usize] = LINKS[(target) as usize];
          i = 0;
          while i < 8 {
            TRANS[((8 * copy) + i) as usize] = TRANS[((8 * target) + i) as usize];
            i = i + 1;
          }
          updating = 1;
          while (cursor > 0 && updating > 0) {
            let mut edge: i32 = (8 * cursor) + symbol;
            if TRANS[(edge) as usize] == target {
              TRANS[(edge) as usize] = copy;
              cursor = LINKS[(cursor) as usize];
            } else {
              updating = 0;
            }
          }
          LINKS[(target) as usize] = copy;
          LINKS[(fresh) as usize] = copy;
        }
      }
      last = fresh;
      pos = pos + 1;
    }
    let mut query_id: i32 = 0;
    while query_id < 512 {
      let mut origin: i32 = ((query_id * 71) + (document * 29)) % 1384;
      let mut size: i32 = 3 + (((query_id * 31) + (document * 21)) % 53);
      let mut state: i32 = 1;
      let mut matched: i32 = 0;
      while (matched < size && state > 0) {
        pos = origin + matched;
        let mut symbol: i32 = (((pos * 31) + ((pos / 13) * 19)) + (document * (pos % 37))) % 8;
        if ((query_id % 3) == 0 && matched == (size / 2)) {
          symbol = (symbol + 3) % 8;
        }
        state = TRANS[((8 * state) + symbol) as usize];
        if state > 0 {
          matched = matched + 1;
        }
      }
      digest = mix(digest, matched);
      query_id = query_id + 1;
    }
    document = document + 1;
  }
  return digest;
}
