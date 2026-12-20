#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut CALIBRATION: [i32; 64] = [0; 64];
static mut FILTERED: [i32; 64] = [0; 64];
static mut STATE_AT: [i32; 64] = [0; 64];
static mut PERSISTENCE: [i32; 64] = [0; 64];
static mut FAULTS: [i32; 64] = [0; 64];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut installation: i32 = 0;
  while installation < 28 {
    core::ptr::write_bytes((&raw mut STATE_AT).cast::<u8>(), 0, (64 * 4) as usize);
    core::ptr::write_bytes((&raw mut PERSISTENCE).cast::<u8>(), 0, (64 * 4) as usize);
    core::ptr::write_bytes((&raw mut FAULTS).cast::<u8>(), 0, (64 * 4) as usize);
    let mut station: i32 = 0;
    while station < 64 {
      CALIBRATION[(station) as usize] = 100 + (((station * 97) + (installation * 71)) % 281);
      FILTERED[(station) as usize] = CALIBRATION[(station) as usize];
      station = station + 1;
    }
    let mut t: i32 = 0;
    while t < 768 {
      station = 0;
      while station < 64 {
        let mut phase: i32 = (((t * 17) + (station * 31)) + (installation * 71)) % 157;
        let mut signal: i32 = (CALIBRATION[(station) as usize] + ((((t * 71) + ((t / 27) * 19)) + (station * 31)) % 67)) - 31;
        if phase > 91 {
          signal = (signal + 81) + (((phase * 13) + (station * 17)) % 61);
        }
        if ((((station * 47) + (installation * 37)) + (t * 31)) % 87) < 3 {
          FAULTS[(station) as usize] = FAULTS[(station) as usize] + 1;
        } else {
          let mut smoothed: i32 = ((FILTERED[(station) as usize] * 3) + signal) / 4;
          FILTERED[(station) as usize] = smoothed;
          let mut state: i32 = STATE_AT[(station) as usize];
          let mut goal_state: i32 = state;
          let mut center: i32 = CALIBRATION[(station) as usize];
          if (state == 0 && smoothed >= (center + 62)) {
            goal_state = 1;
          } else if (state == 1 && smoothed >= (center + 94)) {
            goal_state = 2;
          } else if (state == 2 && smoothed < (center + 75)) {
            goal_state = 1;
          } else if (state == 1 && smoothed < (center + 45)) {
            goal_state = 0;
          }
          if state != goal_state {
            let mut timer: i32 = PERSISTENCE[(station) as usize] + 1;
            PERSISTENCE[(station) as usize] = timer;
            if timer >= (2 + (station % 5)) {
              STATE_AT[(station) as usize] = goal_state;
              PERSISTENCE[(station) as usize] = 0;
              digest = mix(digest, (((192 * t) + (3 * station)) + goal_state));
            }
          } else {
            PERSISTENCE[(station) as usize] = 0;
          }
        }
        station = station + 1;
      }
      t = t + 1;
    }
    station = 0;
    while station < 64 {
      digest = mix(digest, FAULTS[(station) as usize]);
      digest = mix(digest, FILTERED[(station) as usize]);
      station = station + 1;
    }
    installation = installation + 1;
  }
  return digest;
}
