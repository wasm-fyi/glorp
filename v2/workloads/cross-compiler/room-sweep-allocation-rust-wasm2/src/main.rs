#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut ACTIVE_HEAP: [i32; 2048] = [0; 2048];
static mut START_HEADS: [i32; 720] = [0; 720];
static mut EVENT_LINKS: [i32; 2048] = [0; 2048];
static mut RELEASE_TIMES: [i32; 2048] = [0; 2048];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(START_HEADS).cast::<i32>(), 0, 720);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut day: i32 = 0;
  while day < 24 {
    reset_working_set();
    let mut minute: i32 = 720;
    let mut event_id: i32 = 1;
    while event_id < 2048 {
      let mut start: i32 = ((event_id * 101) + (((event_id % 17) * day) * 13)) % 720;
      if (event_id % 5) < 2 {
        start = 220 + (event_id % 96);
      }
      EVENT_LINKS[(event_id) as usize] = START_HEADS[(start) as usize];
      START_HEADS[(start) as usize] = event_id;
      RELEASE_TIMES[(event_id) as usize] = (start + 5) + (((event_id * 19) + (day * 11)) % 125);
      event_id = event_id + 1;
    }
    let mut used: i32 = 0;
    let mut peak: i32 = 0;
    minute = 0;
    while minute < 720 {
      let mut removing: i32 = 1;
      while removing > 0 {
        if used == 0 {
          removing = 0;
        } else if ACTIVE_HEAP[(0) as usize] > minute {
          removing = 0;
        } else {
          used = used - 1;
          let mut replacement: i32 = ACTIVE_HEAP[(used) as usize];
          let mut slot: i32 = 0;
          let mut fixing: i32 = 1;
          while fixing > 0 {
            let mut child: i32 = (2 * slot) + 1;
            if child >= used {
              fixing = 0;
            } else {
              if (child + 1) < used {
                if ACTIVE_HEAP[(child + 1) as usize] < ACTIVE_HEAP[(child) as usize] {
                  child = child + 1;
                }
              }
              if ACTIVE_HEAP[(child) as usize] >= replacement {
                fixing = 0;
              } else {
                ACTIVE_HEAP[(slot) as usize] = ACTIVE_HEAP[(child) as usize];
                slot = child;
              }
            }
          }
          ACTIVE_HEAP[(slot) as usize] = replacement;
        }
      }
      event_id = START_HEADS[(minute) as usize];
      while event_id > 0 {
        let mut release: i32 = RELEASE_TIMES[(event_id) as usize];
        let mut slot: i32 = used;
        let mut fixing: i32 = 1;
        while (slot > 0 && fixing > 0) {
          let mut parent: i32 = (slot - 1) / 2;
          if ACTIVE_HEAP[(parent) as usize] <= release {
            fixing = 0;
          } else {
            ACTIVE_HEAP[(slot) as usize] = ACTIVE_HEAP[(parent) as usize];
            slot = parent;
          }
        }
        ACTIVE_HEAP[(slot) as usize] = release;
        used = used + 1;
        if used > peak {
          peak = used;
        }
        event_id = EVENT_LINKS[(event_id) as usize];
      }
      digest = mix(digest, used);
      minute = minute + 1;
    }
    digest = mix(digest, peak);
    day = day + 1;
  }
  return digest;
}
