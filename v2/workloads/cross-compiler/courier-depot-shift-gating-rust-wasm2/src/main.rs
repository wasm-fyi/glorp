#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut ACCEPTED: [i32; 64] = [0; 64];
static mut WAITS: [i32; 64] = [0; 64];
static mut ACTIVE_STAFF: [i32; 64] = [0; 64];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(ACCEPTED).cast::<i32>(), 0, 64);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(WAITS).cast::<i32>(), 0, 64);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(ACTIVE_STAFF).cast::<i32>(), 0, 64);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut cycle: i32 = 0;
  while cycle < 33 {
    reset_working_set();
    let mut depot: i32 = 0;
    let mut minute: i32 = 0;
    while minute < 360 {
      depot = 0;
      while depot < 64 {
        let mut inbound: i32 = (((31 * depot) + (29 * minute)) + ((minute / 17) * cycle)) % 91;
        let mut waiting: i32 = WAITS[(depot) as usize] + inbound;
        if (waiting > 81 && ACTIVE_STAFF[(depot) as usize] < 6) {
          ACTIVE_STAFF[(depot) as usize] = ACTIVE_STAFF[(depot) as usize] + 1;
        } else if (waiting < 29 && ACTIVE_STAFF[(depot) as usize] > 0) {
          ACTIVE_STAFF[(depot) as usize] = ACTIVE_STAFF[(depot) as usize] - 1;
        }
        let mut shipped: i32 = (14 + (ACTIVE_STAFF[(depot) as usize] * 6)) + (depot % 11);
        if shipped > waiting {
          shipped = waiting;
        }
        WAITS[(depot) as usize] = waiting - shipped;
        if WAITS[(depot) as usize] > 137 {
          WAITS[(depot) as usize] = 137;
        }
        ACCEPTED[(depot) as usize] = ACCEPTED[(depot) as usize] + shipped;
        depot = depot + 1;
      }
      minute = minute + 1;
    }
    depot = 0;
    while depot < 64 {
      digest = mix(digest, ((ACCEPTED[(depot) as usize] + (91 * WAITS[(depot) as usize])) + ACTIVE_STAFF[(depot) as usize]));
      depot = depot + 1;
    }
    cycle = cycle + 1;
  }
  return digest;
}
