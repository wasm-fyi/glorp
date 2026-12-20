#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut START: [i32; 384] = [0; 384];
static mut FINISH: [i32; 384] = [0; 384];
static mut REWARD: [i32; 384] = [0; 384];
static mut PREV: [i32; 384] = [0; 384];
static mut OPTIMUM: [i32; 385] = [0; 385];
static mut TAKE: [i32; 384] = [0; 384];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut calendar: i32 = 0;
  while calendar < 60 {
    let mut i: i32 = 0;
    while i < 384 {
      let mut s: i32 = (((i * 941) + ((i / 17) * 53)) + (calendar * 829)) % 4096;
      let mut e: i32 = (s + (((i * i) + (calendar * 23)) % 127)) + 1;
      let mut w: i32 = (((i * 127) + (calendar * (i % 19))) % 281) + 1;
      let mut j: i32 = i;
      while (j > 0 && FINISH[(j - 1) as usize] > e) {
        FINISH[(j) as usize] = FINISH[(j - 1) as usize];
        REWARD[(j) as usize] = REWARD[(j - 1) as usize];
        START[(j) as usize] = START[(j - 1) as usize];
        j = j - 1;
      }
      FINISH[(j) as usize] = e;
      REWARD[(j) as usize] = w;
      START[(j) as usize] = s;
      i = i + 1;
    }
    OPTIMUM[(0) as usize] = 0;
    i = 0;
    while i < 384 {
      let mut lo: i32 = 0;
      let mut hi: i32 = i;
      while lo < hi {
        let mut mid: i32 = (lo + hi) / 2;
        if FINISH[(mid) as usize] <= START[(i) as usize] {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      PREV[(i) as usize] = lo;
      let mut gain: i32 = REWARD[(i) as usize] + OPTIMUM[(lo) as usize];
      TAKE[(i) as usize] = 0;
      OPTIMUM[(i + 1) as usize] = OPTIMUM[(i) as usize];
      if gain > OPTIMUM[(i) as usize] {
        TAKE[(i) as usize] = 1;
        OPTIMUM[(i + 1) as usize] = gain;
      }
      i = i + 1;
    }
    i = 384;
    digest = mix(digest, OPTIMUM[(i) as usize]);
    while i > 0 {
      let mut j: i32 = i - 1;
      if TAKE[(j) as usize] != 0 {
        digest = mix(digest, START[(j) as usize]);
        digest = mix(digest, FINISH[(j) as usize]);
        i = PREV[(j) as usize];
      } else {
        i = j;
      }
    }
    calendar = calendar + 1;
  }
  return digest;
}
