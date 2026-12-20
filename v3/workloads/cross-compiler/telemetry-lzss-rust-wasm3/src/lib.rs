#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut INPUT: [i32; 4096] = [0; 4096];
static mut OUTPUT: [i32; 4096] = [0; 4096];
static mut TOKENS: [i32; 8192] = [0; 8192];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut batch: i32 = 0;
  while batch < 10 {
    let mut i: i32 = 0;
    while i < 4096 {
      let mut channel: i32 = (i / 19) % 6;
      INPUT[(i) as usize] = ((((i % 19) * 59) + (channel * 41)) + batch) % 251;
      if (i % 277) < 11 {
        INPUT[(i) as usize] = ((i * 199) + (batch * 143)) % 251;
      }
      i = i + 1;
    }
    i = 0;
    let mut used: i32 = 0;
    while i < 4096 {
      let mut best: i32 = 3;
      let mut offset: i32 = 0;
      let mut distance: i32 = 1;
      while (distance <= 256 && distance <= i) {
        if INPUT[(i - distance) as usize] == INPUT[(i) as usize] {
          let mut length: i32 = 1;
          while (length < 31 && (i + length) < 4096 && INPUT[((i + length) - distance) as usize] == INPUT[(i + length) as usize]) {
            length = length + 1;
          }
          if length > best {
            best = length;
            offset = distance;
          }
        }
        distance = distance + 1;
      }
      if offset == 0 {
        TOKENS[(used) as usize] = INPUT[(i) as usize];
        used = used + 1;
        i = i + 1;
      } else {
        TOKENS[(used) as usize] = 256 + best;
        TOKENS[(used + 1) as usize] = offset;
        used = used + 2;
        i = i + best;
      }
    }
    let mut pos: i32 = 0;
    i = 0;
    while i < used {
      let mut token: i32 = TOKENS[(i) as usize];
      digest = mix(digest, token);
      i = i + 1;
      if token < 256 {
        OUTPUT[(pos) as usize] = token;
        pos = pos + 1;
      } else {
        let mut distance: i32 = TOKENS[(i) as usize];
        digest = mix(digest, distance);
        i = i + 1;
        let mut left: i32 = token - 256;
        while left > 0 {
          OUTPUT[(pos) as usize] = OUTPUT[(pos - distance) as usize];
          pos = pos + 1;
          left = left - 1;
        }
      }
    }
    if pos != 4096 {
      return (-1);
    }
    i = 0;
    while i < pos {
      if OUTPUT[(i) as usize] != INPUT[(i) as usize] {
        return (-1);
      }
      digest = mix(digest, OUTPUT[(i) as usize]);
      i = i + 1;
    }
    batch = batch + 1;
  }
  return digest;
}
