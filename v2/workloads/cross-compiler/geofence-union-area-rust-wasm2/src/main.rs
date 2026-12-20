#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut CHANGE_HEAD: [i32; 257] = [0; 257];
static mut EVENT_NEXT: [i32; 1025] = [0; 1025];
static mut EVENT_LOWER: [i32; 1025] = [0; 1025];
static mut EVENT_UPPER: [i32; 1025] = [0; 1025];
static mut COVERAGE_UNITS: [i32; 192] = [0; 192];
static mut PREVIOUS_MASK: [i32; 192] = [0; 192];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(COVERAGE_UNITS).cast::<i32>(), 0, 192);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(PREVIOUS_MASK).cast::<i32>(), 0, 192);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut zone: i32 = 0;
  while zone < 30 {
    let mut x: i32 = 0;
    while x <= 256 {
      CHANGE_HEAD[(x) as usize] = 0;
      x = x + 1;
    }
    reset_working_set();
    let mut y: i32 = 192;
    let mut item: i32 = 0;
    while item < 512 {
      let mut left: i32 = (((item * 73) + ((item / 17) * 47)) + (zone * 37)) % 256;
      let mut lower: i32 = (((item * 31) + ((item / 19) * 13)) + (zone * 71)) % 192;
      let mut right: i32 = (left + 1) + (((item * 19) + (zone * 17)) % 27);
      let mut upper: i32 = (lower + 1) + (((item * 83) + (zone * 41)) % 19);
      if right > 256 {
        right = 256;
      }
      if upper > 192 {
        upper = 192;
      }
      let mut opening: i32 = (item * 2) + 1;
      let mut closing: i32 = opening + 1;
      EVENT_NEXT[(opening) as usize] = CHANGE_HEAD[(left) as usize];
      EVENT_LOWER[(opening) as usize] = lower;
      EVENT_UPPER[(opening) as usize] = upper;
      CHANGE_HEAD[(left) as usize] = opening;
      EVENT_NEXT[(closing) as usize] = CHANGE_HEAD[(right) as usize];
      EVENT_LOWER[(closing) as usize] = lower;
      EVENT_UPPER[(closing) as usize] = upper;
      CHANGE_HEAD[(right) as usize] = closing;
      item = item + 1;
    }
    let mut area: i32 = 0;
    let mut perimeter: i32 = 0;
    x = 0;
    while x <= 256 {
      let mut event_id: i32 = CHANGE_HEAD[(x) as usize];
      while event_id > 0 {
        y = EVENT_LOWER[(event_id) as usize];
        let mut upper: i32 = EVENT_UPPER[(event_id) as usize];
        let mut direction: i32 = 1;
        if (event_id % 2) == 0 {
          direction = (-1);
        }
        while y < upper {
          COVERAGE_UNITS[(y) as usize] = COVERAGE_UNITS[(y) as usize] + direction;
          y = y + 1;
        }
        event_id = EVENT_NEXT[(event_id) as usize];
      }
      y = 0;
      let mut below: i32 = 0;
      while y < 192 {
        let mut state: i32 = 0;
        if COVERAGE_UNITS[(y) as usize] > 0 {
          state = 1;
        }
        if state != below {
          perimeter = perimeter + 1;
        }
        if state != PREVIOUS_MASK[(y) as usize] {
          perimeter = perimeter + 1;
        }
        PREVIOUS_MASK[(y) as usize] = state;
        below = state;
        area = area + state;
        y = y + 1;
      }
      perimeter = perimeter + below;
      x = x + 1;
    }
    digest = mix(digest, area);
    digest = mix(digest, perimeter);
    zone = zone + 1;
  }
  return digest;
}
