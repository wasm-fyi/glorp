#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut TIMESTAMPS: [i32; 192] = [0; 192];
static mut POSITIONS: [i32; 192] = [0; 192];
static mut TANGENT: [i32; 192] = [0; 192];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut shaft: i32 = 0;
  while shaft < 36 {
    let mut tick: i32 = 0;
    let mut value: i32 = 2048;
    core::ptr::write_bytes((&raw mut TANGENT).cast::<u8>(), 0, (192 * 4) as usize);
    let mut point: i32 = 0;
    while point < 192 {
      tick = (tick + 4) + ((((point * 41) + (shaft * 29)) + ((point / 17) * 11)) % 17);
      let mut speed: i32 = ((((point * 17) + (shaft * 31)) + ((point / 23) * 7)) % 71) - 30;
      value = value + speed;
      TIMESTAMPS[(point) as usize] = tick;
      POSITIONS[(point) as usize] = value;
      point = point + 1;
    }
    point = 1;
    while point < 191 {
      let mut left: i32 = POSITIONS[(point) as usize] - POSITIONS[(point - 1) as usize];
      let mut right: i32 = POSITIONS[(point + 1) as usize] - POSITIONS[(point) as usize];
      if (left * right) > 0 {
        let mut dtl: i32 = TIMESTAMPS[(point) as usize] - TIMESTAMPS[(point - 1) as usize];
        let mut dtr: i32 = TIMESTAMPS[(point + 1) as usize] - TIMESTAMPS[(point) as usize];
        TANGENT[(point) as usize] = ((left + right) * 64) / (dtl + dtr);
        let mut low: i32 = (left * 64) / dtl;
        let mut high: i32 = (right * 64) / dtr;
        if low < 0 {
          low = 0 - low;
        }
        if high < 0 {
          high = 0 - high;
        }
        if high < low {
          low = high;
        }
        if TANGENT[(point) as usize] > (2 * low) {
          TANGENT[(point) as usize] = 2 * low;
        }
        if TANGENT[(point) as usize] < (0 - (2 * low)) {
          TANGENT[(point) as usize] = 0 - (2 * low);
        }
      }
      point = point + 1;
    }
    let mut span: i32 = 0;
    let mut filtered: i32 = POSITIONS[(0) as usize];
    let mut previous: i32 = POSITIONS[(0) as usize];
    let mut last_slope: i32 = 0;
    tick = TIMESTAMPS[(0) as usize];
    while tick < TIMESTAMPS[(191) as usize] {
      while TIMESTAMPS[(span + 1) as usize] <= tick {
        span = span + 1;
      }
      let mut interval: i32 = TIMESTAMPS[(span + 1) as usize] - TIMESTAMPS[(span) as usize];
      let mut offset: i32 = ((tick - TIMESTAMPS[(span) as usize]) * 64) / interval;
      let mut t2: i32 = (offset * offset) / 64;
      let mut t3: i32 = (t2 * offset) / 64;
      let mut a: i32 = ((2 * t3) - (3 * t2)) + 64;
      let mut b: i32 = (t3 - (2 * t2)) + offset;
      let mut c: i32 = (3 * t2) - (2 * t3);
      let mut d: i32 = t3 - t2;
      let mut left_slope: i32 = (TANGENT[(span) as usize] * interval) / 64;
      let mut right_slope: i32 = (TANGENT[(span + 1) as usize] * interval) / 64;
      value = ((((a * POSITIONS[(span) as usize]) + (b * left_slope)) + (c * POSITIONS[(span + 1) as usize])) + (d * right_slope)) / 64;
      filtered = ((3 * filtered) + value) / 4;
      let mut slope: i32 = filtered - previous;
      let mut acceleration: i32 = slope - last_slope;
      digest = mix(digest, ((8192 + (filtered * 2)) + acceleration));
      previous = filtered;
      last_slope = slope;
      tick = tick + 3;
    }
    shaft = shaft + 1;
  }
  return digest;
}
