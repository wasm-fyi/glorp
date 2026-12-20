#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut DELTA_X: [i32; 288] = [0; 288];
static mut DELTA_Y: [i32; 288] = [0; 288];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut frame: i32 = 0;
  while frame < 34 {
    let mut original_x: i32 = (((frame * 17) + 41) % 73) - 36;
    let mut original_y: i32 = (((frame * 19) + 71) % 85) - 42;
    let mut i: i32 = 0;
    while i < 288 {
      let mut nx: i32 = ((((i * 37) + (frame * 31)) + ((i / 17) * 19)) % 11) - 5;
      let mut ny: i32 = ((((i * 47) + (frame * 43)) + ((i / 19) * 31)) % 13) - 6;
      if (((i * 71) + (frame * 13)) % 97) < 27 {
        nx = (((i * 71) + (frame * 13)) % 119) - 59;
        ny = (((i * 37) + (frame * 73)) % 139) - 69;
      }
      DELTA_X[(i) as usize] = original_x + nx;
      DELTA_Y[(i) as usize] = original_y + ny;
      i = i + 1;
    }
    let mut trial: i32 = 0;
    let mut inlier_best: i32 = 0;
    let mut cost_best: i32 = 10000000;
    let mut pick_x: i32 = 0;
    let mut pick_y: i32 = 0;
    while trial < 80 {
      let mut candidate: i32 = ((trial * 71) + (frame * 31)) % 288;
      let mut x: i32 = DELTA_X[(candidate) as usize];
      let mut y: i32 = DELTA_Y[(candidate) as usize];
      let mut count: i32 = 0;
      let mut cost: i32 = 0;
      i = 0;
      while i < 288 {
        let mut dx: i32 = DELTA_X[(i) as usize] - x;
        let mut dy: i32 = DELTA_Y[(i) as usize] - y;
        let mut error_value: i32 = (dx * dx) + (dy * dy);
        if error_value <= 113 {
          count = count + 1;
          cost = cost + error_value;
        }
        i = i + 1;
      }
      if (count > inlier_best || (count == inlier_best && cost < cost_best)) {
        inlier_best = count;
        cost_best = cost;
        pick_x = x;
        pick_y = y;
      }
      trial = trial + 1;
    }
    let mut sum_x: i32 = 0;
    let mut sum_y: i32 = 0;
    i = 0;
    while i < 288 {
      let mut x: i32 = DELTA_X[(i) as usize];
      let mut y: i32 = DELTA_Y[(i) as usize];
      let mut dx: i32 = x - pick_x;
      let mut dy: i32 = y - pick_y;
      if ((dx * dx) + (dy * dy)) <= 113 {
        sum_x = sum_x + x;
        sum_y = sum_y + y;
      }
      i = i + 1;
    }
    let mut center_x: i32 = sum_x / inlier_best;
    let mut center_y: i32 = sum_y / inlier_best;
    digest = mix(digest, (center_x + 1024));
    digest = mix(digest, (center_y + 1024));
    digest = mix(digest, inlier_best);
    digest = mix(digest, cost_best);
    frame = frame + 1;
  }
  return digest;
}
