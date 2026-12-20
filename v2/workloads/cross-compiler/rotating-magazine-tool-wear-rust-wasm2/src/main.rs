#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut WEAR: [i32; 72] = [0; 72];
static mut INSTALLED: [i32; 72] = [0; 72];
static mut RENEWALS: [i32; 12] = [0; 12];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(WEAR).cast::<i32>(), 0, 72);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(INSTALLED).cast::<i32>(), 0, 72);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut batch: i32 = 0;
  while batch < 34 {
    reset_working_set();
    let mut tool: i32 = 0;
    let mut band: i32 = 0;
    while band < 12 {
      RENEWALS[(band) as usize] = 0;
      band = band + 1;
    }
    let mut operation: i32 = 0;
    let mut cursor: i32 = batch % 72;
    let mut service_time: i32 = 0;
    while operation < 2550 {
      band = (((29 * operation) + (7 * (operation / 11))) + (5 * batch)) % 12;
      let mut depth: i32 = 2 + (((31 * operation) + (3 * batch)) % 35);
      let mut distance: i32 = 0;
      let mut found: i32 = 0;
      while (distance < 72 && found == 0) {
        tool = (cursor + distance) % 72;
        if (tool % 12) == band {
          if (WEAR[(tool) as usize] + depth) < 210 {
            WEAR[(tool) as usize] = WEAR[(tool) as usize] + depth;
            INSTALLED[(tool) as usize] = INSTALLED[(tool) as usize] + 1;
            cursor = tool;
            service_time = (service_time + distance) + depth;
            found = 1;
          } else {
            WEAR[(tool) as usize] = 0;
            RENEWALS[(band) as usize] = RENEWALS[(band) as usize] + 1;
            service_time = (service_time + 23) + distance;
          }
        }
        distance = distance + 1;
      }
      operation = operation + 1;
    }
    band = 0;
    while band < 12 {
      digest = mix(digest, RENEWALS[(band) as usize]);
      band = band + 1;
    }
    tool = 0;
    while tool < 72 {
      digest = mix(digest, (INSTALLED[(tool) as usize] + WEAR[(tool) as usize]));
      tool = tool + 1;
    }
    digest = mix(digest, service_time);
    batch = batch + 1;
  }
  return digest;
}
