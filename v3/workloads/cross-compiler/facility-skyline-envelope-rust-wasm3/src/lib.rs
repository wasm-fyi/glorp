#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut HEAD_AT: [i32; 513] = [0; 513];
static mut NEXT_EVENT: [i32; 1537] = [0; 1537];
static mut HEIGHT_OF: [i32; 1537] = [0; 1537];
static mut POPULATION: [i32; 257] = [0; 257];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut facility: i32 = 0;
  while facility < 30 {
    let mut x: i32 = 0;
    while x <= 512 {
      HEAD_AT[(x) as usize] = 0;
      x = x + 1;
    }
    let mut elevation: i32 = 0;
    while elevation <= 256 {
      POPULATION[(elevation) as usize] = 0;
      elevation = elevation + 1;
    }
    let mut item: i32 = 0;
    while item < 768 {
      let mut left: i32 = (((item * 131) + ((item / 29) * 17)) + (facility * 67)) % 512;
      let mut right: i32 = (left + 2) + (((item * 17) + (facility * 23)) % 57);
      if right > 512 {
        right = 512;
      }
      elevation = 1 + ((((item * 31) + ((item / 17) * 7)) + (facility * 43)) % 256);
      let mut open_edge: i32 = (item * 2) + 1;
      let mut close_edge: i32 = open_edge + 1;
      NEXT_EVENT[(open_edge) as usize] = HEAD_AT[(left) as usize];
      HEIGHT_OF[(open_edge) as usize] = elevation;
      HEAD_AT[(left) as usize] = open_edge;
      NEXT_EVENT[(close_edge) as usize] = HEAD_AT[(right) as usize];
      HEIGHT_OF[(close_edge) as usize] = elevation;
      HEAD_AT[(right) as usize] = close_edge;
      item = item + 1;
    }
    x = 0;
    let mut peak: i32 = 0;
    let mut previous: i32 = 0;
    let mut filled_area: i32 = 0;
    while x <= 512 {
      let mut event_id: i32 = HEAD_AT[(x) as usize];
      while event_id > 0 {
        elevation = HEIGHT_OF[(event_id) as usize];
        if (event_id % 2) == 1 {
          POPULATION[(elevation) as usize] = POPULATION[(elevation) as usize] + 1;
          if elevation > peak {
            peak = elevation;
          }
        } else {
          POPULATION[(elevation) as usize] = POPULATION[(elevation) as usize] - 1;
        }
        event_id = NEXT_EVENT[(event_id) as usize];
      }
      while (peak > 0 && POPULATION[(peak) as usize] == 0) {
        peak = peak - 1;
      }
      if peak != previous {
        digest = mix(digest, x);
        digest = mix(digest, peak);
        previous = peak;
      }
      filled_area = filled_area + peak;
      x = x + 1;
    }
    digest = mix(digest, filled_area);
    facility = facility + 1;
  }
  return digest;
}
