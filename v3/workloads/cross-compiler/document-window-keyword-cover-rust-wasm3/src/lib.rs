#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut TERMS: [i32; 2048] = [0; 2048];
static mut REQUIRED: [i32; 64] = [0; 64];
static mut SEEN: [i32; 64] = [0; 64];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut volume: i32 = 0;
  while volume < 26 {
    let mut pos: i32 = 0;
    while pos < 2048 {
      TERMS[(pos) as usize] = ((((pos * 23) + ((pos / 11) * 73)) + (volume * 19)) + ((pos / 91) * volume)) % 64;
      pos = pos + 1;
    }
    let mut request: i32 = 0;
    while request < 80 {
      let mut term: i32 = 0;
      while term < 64 {
        REQUIRED[(term) as usize] = 0;
        SEEN[(term) as usize] = 0;
        term = term + 1;
      }
      let mut remaining: i32 = 5 + (request % 11);
      let mut size: i32 = remaining;
      let mut keyword: i32 = 0;
      while keyword < size {
        term = ((((request * 137) + (keyword * 71)) + ((keyword / 3) * 31)) + (volume * 97)) % 64;
        REQUIRED[(term) as usize] = REQUIRED[(term) as usize] + 1;
        keyword = keyword + 1;
      }
      let mut left: i32 = 0;
      let mut right: i32 = 0;
      let mut best: i32 = 2049;
      let mut earliest: i32 = 2048;
      while right < 2048 {
        term = TERMS[(right) as usize];
        if SEEN[(term) as usize] < REQUIRED[(term) as usize] {
          remaining = remaining - 1;
        }
        SEEN[(term) as usize] = SEEN[(term) as usize] + 1;
        while remaining == 0 {
          let mut length: i32 = (right - left) + 1;
          if length < best {
            best = length;
            earliest = left;
          }
          term = TERMS[(left) as usize];
          SEEN[(term) as usize] = SEEN[(term) as usize] - 1;
          if SEEN[(term) as usize] < REQUIRED[(term) as usize] {
            remaining = remaining + 1;
          }
          left = left + 1;
        }
        right = right + 1;
      }
      digest = mix(digest, earliest);
      digest = mix(digest, best);
      request = request + 1;
    }
    volume = volume + 1;
  }
  return digest;
}
