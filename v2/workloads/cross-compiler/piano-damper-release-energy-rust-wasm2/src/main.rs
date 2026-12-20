#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut AMPLITUDE: [i32; 88] = [0; 88];
static mut TARGET_AMP: [i32; 88] = [0; 88];
static mut RELEASE_TICK: [i32; 88] = [0; 88];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(AMPLITUDE).cast::<i32>(), 0, 88);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(RELEASE_TICK).cast::<i32>(), 0, 88);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut performance: i32 = 0;
  while performance < 45 {
    reset_working_set();
    let mut note: i32 = 0;
    let mut tick: i32 = 0;
    while tick < 240 {
      let mut attack: i32 = ((17 * tick) + (11 * performance)) % 88;
      AMPLITUDE[(attack) as usize] = 370 + (((19 * tick) + (17 * performance)) % 600);
      RELEASE_TICK[(attack) as usize] = (tick + 3) + (tick % 17);
      let mut pedal: i32 = ((tick / 7) + performance) % 5;
      note = 0;
      while note < 88 {
        let mut level: i32 = AMPLITUDE[(note) as usize];
        if tick >= RELEASE_TICK[(note) as usize] {
          level = (level * (7 + pedal)) / 13;
        } else {
          level = (level * 17) / 19;
        }
        if (note >= 12 && pedal >= 3) {
          level = level + (AMPLITUDE[(note - 12) as usize] / 19);
        }
        TARGET_AMP[(note) as usize] = level;
        note = note + 1;
      }
      note = 0;
      let mut envelope: i32 = 0;
      while note < 88 {
        AMPLITUDE[(note) as usize] = TARGET_AMP[(note) as usize];
        envelope = envelope + (AMPLITUDE[(note) as usize] * (1 + (note % 7)));
        note = note + 1;
      }
      if (tick % 6) == 5 {
        digest = mix(digest, envelope);
      }
      tick = tick + 1;
    }
    performance = performance + 1;
  }
  return digest;
}
