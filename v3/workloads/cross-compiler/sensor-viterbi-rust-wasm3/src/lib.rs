#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut PREVIOUS_COST: [i32; 8] = [0; 8];
static mut STEP_COST: [i32; 8] = [0; 8];
static mut BACKTRACE: [i32; 12288] = [0; 12288];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut session: i32 = 0;
  while session < 16 {
    let mut state: i32 = 0;
    while state < 8 {
      PREVIOUS_COST[(state) as usize] = ((state + session) % 8) * 17;
      state = state + 1;
    }
    let mut tick: i32 = 0;
    while tick < 1536 {
      let mut hidden: i32 = (((tick / 21) + session) + ((tick / 93) * 5)) % 8;
      let mut observed: i32 = (((hidden * 13) + 5) + (((tick * 19) + (session * 7)) % 11)) % 37;
      if (tick % 19) < 3 {
        observed = ((tick * 31) + (session * 13)) % 37;
      }
      state = 0;
      while state < 8 {
        let mut emission: i32 = observed - (((state * 13) + 10) % 37);
        let mut choice: i32 = 0;
        let mut best: i32 = 10000000;
        let mut prior: i32 = 0;
        while prior < 8 {
          let mut change: i32 = ((8 + state) - prior) % 8;
          let mut cost: i32 = (PREVIOUS_COST[(prior) as usize] + (change * change)) + 3;
          if change == 7 {
            cost = PREVIOUS_COST[(prior) as usize] + 6;
          }
          if cost < best {
            best = cost;
            choice = prior;
          }
          prior = prior + 1;
        }
        STEP_COST[(state) as usize] = best + (emission * emission);
        BACKTRACE[((tick * 8) + state) as usize] = choice;
        state = state + 1;
      }
      state = 0;
      while state < 8 {
        PREVIOUS_COST[(state) as usize] = STEP_COST[(state) as usize];
        state = state + 1;
      }
      tick = tick + 1;
    }
    let mut best_state: i32 = 0;
    state = 1;
    while state < 8 {
      if PREVIOUS_COST[(state) as usize] < PREVIOUS_COST[(best_state) as usize] {
        best_state = state;
      }
      state = state + 1;
    }
    digest = mix(digest, PREVIOUS_COST[(best_state) as usize]);
    while tick > 0 {
      tick = tick - 1;
      digest = mix(digest, best_state);
      best_state = BACKTRACE[((tick * 8) + best_state) as usize];
    }
    session = session + 1;
  }
  return digest;
}
