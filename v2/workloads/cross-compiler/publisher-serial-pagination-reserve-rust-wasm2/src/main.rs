#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut OCCUPANCY: [i32; 64] = [0; 64];
static mut BASE_SECTION: [i32; 64] = [0; 64];
static mut REVENUE: [i32; 8] = [0; 8];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BASE_SECTION).cast::<i32>(), 0, 64);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(OCCUPANCY).cast::<i32>(), 0, 64);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut issue: i32 = 0;
  while issue < 71 {
    reset_working_set();
    let mut page: i32 = 0;
    let mut service: i32 = 0;
    while service < 8 {
      REVENUE[(service) as usize] = 0;
      service = service + 1;
    }
    page = 0;
    while page < 64 {
      BASE_SECTION[(page) as usize] = ((3 * page) + (11 * issue)) % 8;
      OCCUPANCY[(page) as usize] = ((17 * page) + (13 * issue)) % 40;
      page = page + 1;
    }
    let mut job: i32 = 0;
    while job < 243 {
      let mut section: i32 = ((job * 67) + (19 * issue)) % 8;
      let mut needed: i32 = 7 + (((job * 29) + (issue * 7)) % 37);
      let mut bid: i32 = 47 + (((job * 31) + (issue * 13)) % 204);
      let mut best: i32 = 64;
      let mut peak: i32 = 0;
      page = 0;
      while page < 64 {
        if (BASE_SECTION[(page) as usize] == section && (OCCUPANCY[(page) as usize] + needed) <= 100 && OCCUPANCY[(page) as usize] >= peak) {
          peak = OCCUPANCY[(page) as usize];
          best = page;
        }
        page = page + 1;
      }
      if best < 64 {
        OCCUPANCY[(best) as usize] = OCCUPANCY[(best) as usize] + needed;
        REVENUE[(section) as usize] = REVENUE[(section) as usize] + (needed * bid);
      } else {
        REVENUE[(section) as usize] = REVENUE[(section) as usize] + (bid / 3);
      }
      job = job + 1;
    }
    service = 0;
    while service < 8 {
      digest = mix(digest, REVENUE[(service) as usize]);
      service = service + 1;
    }
    issue = issue + 1;
  }
  return digest;
}
