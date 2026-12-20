#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}


// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
unsafe fn arm_sine(angle: i32) -> i32 {
  let mut q: i32 = (angle + 72) % 24;
  let mut sign: i32 = 1;
  if q >= 12 {
    q = q - 12;
    sign = (-1);
  }
  if q > 6 {
    q = 12 - q;
  }
  let mut y: i32 = 0;
  if q == 1 {
    y = 265;
  } else if q == 2 {
    y = 512;
  } else if q == 3 {
    y = 724;
  } else if q == 4 {
    y = 887;
  } else if q == 5 {
    y = 989;
  } else if q == 6 {
    y = 1024;
  }
  return sign * y;
}
unsafe fn arm_error(first: i32, second: i32, last: i32, x: i32, y: i32) -> i32 {
  let mut a1: i32 = first;
  let mut a2: i32 = first + second;
  let mut a3: i32 = (first + second) + last;
  let mut dx: i32 = ((((arm_sine((a1 + 6)) * 83) + (arm_sine((a2 + 6)) * 61)) + (arm_sine((a3 + 6)) * 43)) / 1024) - x;
  let mut dy: i32 = ((((arm_sine(a1) * 83) + (arm_sine(a2) * 61)) + (arm_sine(a3) * 43)) / 1024) - y;
  return (dx * dx) + (dy * dy);
}
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut cell: i32 = 0;
  while cell < 34 {
    let mut a: i32 = 0;
    let mut b: i32 = 0;
    let mut c: i32 = 0;
    let mut waypoint: i32 = 0;
    while waypoint < 160 {
      let mut x: i32 = ((((waypoint * 71) + ((waypoint / 17) * 19)) + (cell * 83)) % 273) - 136;
      let mut y: i32 = ((((waypoint * 119) + ((waypoint / 11) * 31)) + (cell * 53)) % 273) - 136;
      let mut error_value: i32 = arm_error(a, b, c, x, y);
      let mut trial: i32 = 0;
      while trial < 9 {
        let mut candidate: i32 = 0;
        let mut winner: i32 = 0;
        let mut best: i32 = error_value;
        while candidate < 6 {
          let mut direction: i32 = 1;
          if (candidate % 2) == 0 {
            direction = (-1);
          }
          let mut aa: i32 = a;
          let mut bb: i32 = b;
          let mut cc: i32 = c;
          if candidate < 2 {
            aa = a + direction;
          } else if candidate < 4 {
            bb = b + direction;
          } else {
            cc = c + direction;
          }
          let mut score: i32 = arm_error(aa, bb, cc, x, y) + 1;
          if score < best {
            best = score;
            winner = candidate + 1;
          }
          candidate = candidate + 1;
        }
        if winner > 0 {
          let mut adjustment: i32 = 1;
          if (winner % 2) == 1 {
            adjustment = (-1);
          }
          if winner <= 2 {
            a = ((a + 24) + adjustment) % 24;
          } else if winner <= 4 {
            b = ((b + 24) + adjustment) % 24;
          } else {
            c = ((c + 24) + adjustment) % 24;
          }
          error_value = best - 1;
        } else {
          trial = 9;
        }
        trial = trial + 1;
      }
      digest = mix(digest, (((a * 576) + (b * 24)) + c));
      digest = mix(digest, error_value);
      waypoint = waypoint + 1;
    }
    cell = cell + 1;
  }
  return digest;
}
