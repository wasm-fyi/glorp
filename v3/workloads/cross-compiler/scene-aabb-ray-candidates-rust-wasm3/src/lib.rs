#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut MIN_X: [i32; 512] = [0; 512];
static mut MAX_X: [i32; 512] = [0; 512];
static mut MIN_Y: [i32; 512] = [0; 512];
static mut MAX_Y: [i32; 512] = [0; 512];
static mut PENDING: [i32; 512] = [0; 512];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scene: i32 = 0;
  while scene < 26 {
    let mut item: i32 = 0;
    while item < 256 {
      let mut sector_x: i32 = (item / 16) % 4;
      let mut sector_y: i32 = (item / 64) % 4;
      let mut x: i32 = (sector_x * 128) + (((item * 97) + (scene * 71)) % 113);
      let mut y: i32 = (sector_y * 128) + (((item * 71) + (scene * 97)) % 113);
      MIN_X[(256 + item) as usize] = x;
      MIN_Y[(256 + item) as usize] = y;
      MAX_X[(256 + item) as usize] = (x + 4) + (((item * 43) + (scene * 17)) % 29);
      MAX_Y[(256 + item) as usize] = (y + 4) + (((item * 37) + (scene * 23)) % 25);
      item = item + 1;
    }
    let mut node_id: i32 = 255;
    while node_id > 0 {
      let mut left: i32 = 2 * node_id;
      let mut right: i32 = left + 1;
      MIN_X[(node_id) as usize] = MIN_X[(left) as usize];
      MIN_Y[(node_id) as usize] = MIN_Y[(left) as usize];
      MAX_X[(node_id) as usize] = MAX_X[(left) as usize];
      MAX_Y[(node_id) as usize] = MAX_Y[(left) as usize];
      if MIN_X[(right) as usize] < MIN_X[(node_id) as usize] {
        MIN_X[(node_id) as usize] = MIN_X[(right) as usize];
      }
      if MIN_Y[(right) as usize] < MIN_Y[(node_id) as usize] {
        MIN_Y[(node_id) as usize] = MIN_Y[(right) as usize];
      }
      if MAX_X[(right) as usize] > MAX_X[(node_id) as usize] {
        MAX_X[(node_id) as usize] = MAX_X[(right) as usize];
      }
      if MAX_Y[(right) as usize] > MAX_Y[(node_id) as usize] {
        MAX_Y[(node_id) as usize] = MAX_Y[(right) as usize];
      }
      node_id = node_id - 1;
    }
    let mut ray_id: i32 = 0;
    while ray_id < 320 {
      let mut x: i32 = ((ray_id * 29) + (scene * 47)) % 99;
      let mut y: i32 = (((ray_id * 31) + (scene * 67)) + ((ray_id / 17) * 13)) % 512;
      let mut slope: i32 = (((ray_id * 53) + (scene * 23)) % 145) - 72;
      let mut hits: i32 = 0;
      let mut hit_ids: i32 = 0;
      PENDING[(0) as usize] = 1;
      let mut depth: i32 = 1;
      while depth > 0 {
        depth = depth - 1;
        node_id = PENDING[(depth) as usize];
        let mut start_x: i32 = MIN_X[(node_id) as usize];
        let mut stop_x: i32 = MAX_X[(node_id) as usize];
        if x > start_x {
          start_x = x;
        }
        if start_x <= stop_x {
          let mut at_start: i32 = (64 * y) + (slope * (start_x - x));
          let mut at_stop: i32 = (64 * y) + (slope * (stop_x - x));
          let mut bottom: i32 = at_start;
          let mut top: i32 = at_stop;
          if at_start > at_stop {
            bottom = at_stop;
            top = at_start;
          }
          if (top >= (64 * MIN_Y[(node_id) as usize]) && bottom <= (64 * MAX_Y[(node_id) as usize])) {
            if node_id >= 256 {
              hits = hits + 1;
              hit_ids = (hit_ids + node_id) - 255;
            } else {
              PENDING[(depth) as usize] = (2 * node_id) + 1;
              PENDING[(depth + 1) as usize] = 2 * node_id;
              depth = depth + 2;
            }
          }
        }
      }
      digest = mix(digest, hits);
      digest = mix(digest, hit_ids);
      ray_id = ray_id + 1;
    }
    scene = scene + 1;
  }
  return digest;
}
