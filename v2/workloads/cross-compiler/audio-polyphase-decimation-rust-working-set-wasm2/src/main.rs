#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut SIGNAL_BLOCK: [i32; 4128] = [0; 4128];
static mut FILTER_TAP: [i32; 32] = [0; 32];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut track: i32 = 0;
  while track < 30 {
    core::ptr::write_bytes((&raw mut SIGNAL_BLOCK).cast::<u8>(), 0, (32 * 4) as usize);
    let mut slot: i32 = 0;
    while slot < 32 {
      let mut distance: i32 = slot;
      if slot >= 16 {
        distance = 31 - slot;
      }
      let mut coefficient: i32 = distance * (distance + 1);
      if ((distance % 6) < 3 && distance < 12) {
        coefficient = 0 - coefficient;
      }
      FILTER_TAP[(slot) as usize] = coefficient;
      slot = slot + 1;
    }
    let mut i: i32 = 0;
    while i < 4096 {
      let mut phase: i32 = (i * (31 + (track % 11))) % 1024;
      if phase >= 512 {
        phase = 1023 - phase;
      }
      let mut overtone: i32 = ((i * (47 + (track % 13))) + ((i / 79) * 17)) % 576;
      if overtone >= 288 {
        overtone = 575 - overtone;
      }
      SIGNAL_BLOCK[(i + 32) as usize] = (((phase - 256) * 31) + ((overtone - 144) * 13)) + (((i * 157) + (track * 13)) % 89);
      i = i + 1;
    }
    let mut current: i32 = 0;
    while current < 4096 {
      let mut phase: i32 = 0;
      let mut filtered: i32 = 0;
      while phase < 4 {
        slot = phase;
        let mut partial: i32 = 0;
        while slot < 32 {
          partial = partial + (FILTER_TAP[(slot) as usize] * SIGNAL_BLOCK[((current + 32) - slot) as usize]);
          slot = slot + 4;
        }
        filtered = filtered + partial;
        phase = phase + 1;
      }
      let mut sample: i32 = filtered / 256;
      if sample > 16000 {
        let mut excess: i32 = sample - 16000;
        sample = 16000 + (excess / 4);
      } else if sample < (-16000) {
        let mut excess: i32 = sample + 16000;
        sample = (-16000) + (excess / 4);
      }
      digest = mix(digest, (sample + 65536));
      current = current + 4;
    }
    track = track + 1;
  }
  return digest;
}
