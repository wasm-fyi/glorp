#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut BAGS: [i32; 85] = [0; 85];
static mut EXCHANGES: [i32; 85] = [0; 85];
static mut FAILURES: [i32; 85] = [0; 85];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BAGS).cast::<i32>(), 0, 85);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(EXCHANGES).cast::<i32>(), 0, 85);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(FAILURES).cast::<i32>(), 0, 85);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut schedule: i32 = 0;
  while schedule < 31 {
    reset_working_set();
    let mut line_id: i32 = 0;
    let mut flight: i32 = 0;
    while flight < 1910 {
      line_id = (((17 * flight) + (5 * (flight / 13))) + (schedule * 11)) % 85;
      let mut candidate: i32 = (line_id + 23) % 85;
      let mut load_size: i32 = 7 + (((flight * 31) + (schedule * 13)) % 147);
      if ((BAGS[(line_id) as usize] + load_size) > 161 && (BAGS[(candidate) as usize] + load_size) <= 161) {
        EXCHANGES[(line_id) as usize] = EXCHANGES[(line_id) as usize] + load_size;
        line_id = candidate;
      }
      if (BAGS[(line_id) as usize] + load_size) > 161 {
        FAILURES[(line_id) as usize] = FAILURES[(line_id) as usize] + load_size;
      } else {
        BAGS[(line_id) as usize] = BAGS[(line_id) as usize] + load_size;
      }
      if (flight % 3) == 2 {
        let mut exit_line: i32 = ((31 * flight) + schedule) % 85;
        BAGS[(exit_line) as usize] = BAGS[(exit_line) as usize] / 3;
      }
      flight = flight + 1;
    }
    line_id = 0;
    while line_id < 85 {
      digest = mix(digest, ((BAGS[(line_id) as usize] + (3 * EXCHANGES[(line_id) as usize])) + (11 * FAILURES[(line_id) as usize])));
      line_id = line_id + 1;
    }
    schedule = schedule + 1;
  }
  return digest;
}
