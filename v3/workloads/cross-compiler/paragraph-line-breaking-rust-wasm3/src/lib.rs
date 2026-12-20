#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut WORD_WIDTH: [i32; 384] = [0; 384];
static mut BREAK_FEE: [i32; 384] = [0; 384];
static mut PLAN_COST: [i32; 385] = [0; 385];
static mut LINE_STOP: [i32; 384] = [0; 384];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut document: i32 = 0;
  while document < 40 {
    let mut words: i32 = 300 + ((document * 47) % 85);
    let mut margin: i32 = 92 + (document % 41);
    let mut pos: i32 = 0;
    while pos < words {
      WORD_WIDTH[(pos) as usize] = 2 + ((((pos * 13) + (document * 7)) + ((pos / 11) * 19)) % 19);
      BREAK_FEE[(pos) as usize] = ((pos * 19) + (document * 17)) % 79;
      pos = pos + 1;
    }
    PLAN_COST[(words) as usize] = 0;
    pos = words;
    while pos > 0 {
      pos = pos - 1;
      let mut width: i32 = 0;
      let mut best: i32 = 100000000;
      let mut best_end: i32 = pos + 1;
      let mut next_pos: i32 = pos;
      while (next_pos < words && width <= margin) {
        width = width + WORD_WIDTH[(next_pos) as usize];
        if width <= margin {
          let mut remaining: i32 = margin - width;
          let mut fee: i32 = PLAN_COST[(next_pos + 1) as usize];
          if (next_pos + 1) < words {
            fee = (fee + ((remaining * remaining) * remaining)) + BREAK_FEE[(next_pos) as usize];
          }
          if fee < best {
            best = fee;
            best_end = next_pos + 1;
          }
        }
        width = width + 2;
        next_pos = next_pos + 1;
      }
      PLAN_COST[(pos) as usize] = best;
      LINE_STOP[(pos) as usize] = best_end;
    }
    digest = mix(digest, PLAN_COST[(0) as usize]);
    pos = 0;
    while pos < words {
      let mut next_pos: i32 = LINE_STOP[(pos) as usize];
      digest = mix(digest, (next_pos - pos));
      pos = next_pos;
    }
    document = document + 1;
  }
  return digest;
}
