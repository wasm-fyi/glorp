#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut LABEL: [i32; 9600] = [0; 9600];
static mut SIZE: [i32; 9600] = [0; 9600];
static mut MINS: [i32; 9600] = [0; 9600];
static mut MAXS: [i32; 9600] = [0; 9600];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
unsafe fn root(x: i32) -> i32 {
  let mut node: i32 = x;
  while LABEL[(node) as usize] != node {
    LABEL[(node) as usize] = LABEL[(LABEL[(node) as usize]) as usize];
    node = LABEL[(node) as usize];
  }
  return node;
}
unsafe fn merge(first: i32, second: i32) -> i32 {
  let mut a: i32 = root(first);
  let mut b: i32 = root(second);
  if a != b {
    if (SIZE[(b) as usize] > SIZE[(a) as usize] || (SIZE[(b) as usize] == SIZE[(a) as usize] && b < a)) {
      let mut temp: i32 = a;
      a = b;
      b = temp;
    }
    LABEL[(b) as usize] = a;
    SIZE[(a) as usize] = SIZE[(a) as usize] + SIZE[(b) as usize];
    if MINS[(b) as usize] < MINS[(a) as usize] {
      MINS[(a) as usize] = MINS[(b) as usize];
    }
    if MAXS[(b) as usize] > MAXS[(a) as usize] {
      MAXS[(a) as usize] = MAXS[(b) as usize];
    }
  }
  return 0;
}
unsafe fn land(p: i32, season: i32) -> i32 {
  let mut x: i32 = p % 120;
  let mut y: i32 = p / 120;
  return (((((x / 9) * (y / 7)) * 5) + ((((x * 79) + (y * 43)) + (season * 37)) % 53)) % 37) / 17;
}
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut season: i32 = 0;
  while season < 30 {
    let mut p: i32 = 0;
    while p < 9600 {
      LABEL[(p) as usize] = p;
      SIZE[(p) as usize] = 1;
      MINS[(p) as usize] = p;
      MAXS[(p) as usize] = p;
      p = p + 1;
    }
    p = 0;
    while p < 9600 {
      let mut h: i32 = land(p, season);
      if h != 0 {
        if ((p % 120) != 0 && land((p - 1), season) == h) {
          let _ = merge(p, (p - 1));
        }
        if (p >= 120 && land((p - 120), season) == h) {
          let _ = merge(p, (p - 120));
        }
      }
      p = p + 1;
    }
    p = 0;
    while p < 9600 {
      if land(p, season) != 0 {
        let mut r: i32 = root(p);
        if p == MINS[(r) as usize] {
          digest = mix(digest, p);
          digest = mix(digest, SIZE[(r) as usize]);
          digest = mix(digest, MAXS[(r) as usize]);
        }
      }
      p = p + 1;
    }
    season = season + 1;
  }
  return digest;
}
