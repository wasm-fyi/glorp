#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut BUCKETS: [i32; 256] = [0; 256];
static mut NEXT_POINT: [i32; 2049] = [0; 2049];
static mut POINT_X: [i32; 2049] = [0; 2049];
static mut POINT_Y: [i32; 2049] = [0; 2049];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BUCKETS).cast::<i32>(), 0, 256);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut survey: i32 = 0;
  while survey < 28 {
    reset_working_set();
    let mut slot: i32 = 256;
    let mut entity_id: i32 = 1;
    while entity_id <= 2048 {
      let mut x: i32 = (((entity_id * 109) + (((entity_id / 37) * survey) * 43)) + (survey * 71)) % 1024;
      let mut y: i32 = (((entity_id * 157) + ((entity_id / 19) * 31)) + (survey * 37)) % 1024;
      slot = ((y / 64) * 16) + (x / 64);
      POINT_X[(entity_id) as usize] = x;
      POINT_Y[(entity_id) as usize] = y;
      NEXT_POINT[(entity_id) as usize] = BUCKETS[(slot) as usize];
      BUCKETS[(slot) as usize] = entity_id;
      entity_id = entity_id + 1;
    }
    let mut request: i32 = 0;
    while request < 160 {
      let mut x: i32 = (((request * 71) + (((request / 11) * survey) * 37)) + (survey * 17)) % 1024;
      let mut y: i32 = (((request * 193) + ((request / 17) * 47)) + (survey * 53)) % 1024;
      let mut radius: i32 = 14 + (((request * 13) + (survey * 17)) % 119);
      let mut cutoff: i32 = radius * radius;
      let mut closest: i32 = cutoff + 1;
      let mut count: i32 = 0;
      let mut low_y: i32 = 0;
      let mut high_y: i32 = 15;
      let mut low_x: i32 = 0;
      let mut high_x: i32 = 15;
      if x >= radius {
        low_x = (x - radius) / 64;
      }
      if y >= radius {
        low_y = (y - radius) / 64;
      }
      if (x + radius) < 1024 {
        high_x = (x + radius) / 64;
      }
      if (y + radius) < 1024 {
        high_y = (y + radius) / 64;
      }
      let mut box_y: i32 = low_y;
      while box_y <= high_y {
        let mut box_x: i32 = low_x;
        while box_x <= high_x {
          entity_id = BUCKETS[((16 * box_y) + box_x) as usize];
          while entity_id > 0 {
            let mut dx: i32 = x - POINT_X[(entity_id) as usize];
            let mut dy: i32 = y - POINT_Y[(entity_id) as usize];
            let mut distance: i32 = (dx * dx) + (dy * dy);
            if distance <= cutoff {
              count = count + 1;
              if distance < closest {
                closest = distance;
              }
            }
            entity_id = NEXT_POINT[(entity_id) as usize];
          }
          box_x = box_x + 1;
        }
        box_y = box_y + 1;
      }
      digest = mix(digest, count);
      digest = mix(digest, closest);
      request = request + 1;
    }
    survey = survey + 1;
  }
  return digest;
}
