#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut COORDINATES_Y: [i32; 512] = [0; 512];
static mut SELECTED: [i32; 512] = [0; 512];
static mut STACK_LEFT: [i32; 512] = [0; 512];
static mut STACK_RIGHT: [i32; 512] = [0; 512];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut survey: i32 = 0;
  while survey < 42 {
    core::ptr::write_bytes((&raw mut SELECTED).cast::<u8>(), 0, (512 * 4) as usize);
    let mut point: i32 = 0;
    while point < 512 {
      let mut phase: i32 = (point * (3 + (survey % 5))) % 190;
      if phase >= 95 {
        phase = 190 - phase;
      }
      COORDINATES_Y[(point) as usize] = (phase * (2 + ((point / 113) % 3))) + (((point * 19) + (survey * 23)) % 27);
      point = point + 1;
    }
    SELECTED[(0) as usize] = 1;
    SELECTED[(511) as usize] = 1;
    STACK_LEFT[(0) as usize] = 0;
    STACK_RIGHT[(0) as usize] = 511;
    let mut depth: i32 = 1;
    let mut tolerance: i32 = 4 + (survey % 14);
    while depth > 0 {
      depth = depth - 1;
      let mut left: i32 = STACK_LEFT[(depth) as usize];
      let mut right: i32 = STACK_RIGHT[(depth) as usize];
      let mut dy: i32 = COORDINATES_Y[(right) as usize] - COORDINATES_Y[(left) as usize];
      let mut dx: i32 = right - left;
      let mut scale: i32 = dx + dy;
      if dy < 0 {
        scale = dx - dy;
      }
      let mut furthest: i32 = 0;
      let mut error_value: i32 = scale * tolerance;
      point = left + 1;
      while point < right {
        let mut vertical: i32 = COORDINATES_Y[(point) as usize] - COORDINATES_Y[(left) as usize];
        let mut cross: i32 = (vertical * dx) - ((point - left) * dy);
        if cross < 0 {
          cross = 0 - cross;
        }
        if cross > error_value {
          error_value = cross;
          furthest = point;
        }
        point = point + 1;
      }
      if furthest > 0 {
        SELECTED[(furthest) as usize] = 1;
        STACK_LEFT[(depth) as usize] = left;
        STACK_RIGHT[(depth) as usize] = furthest;
        STACK_LEFT[(depth + 1) as usize] = furthest;
        STACK_RIGHT[(depth + 1) as usize] = right;
        depth = depth + 2;
      }
    }
    point = 0;
    while point < 512 {
      if SELECTED[(point) as usize] == 1 {
        digest = mix(digest, point);
        digest = mix(digest, COORDINATES_Y[(point) as usize]);
      }
      point = point + 1;
    }
    survey = survey + 1;
  }
  return digest;
}
