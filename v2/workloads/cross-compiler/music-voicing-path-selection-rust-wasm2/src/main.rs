#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut CANDIDATE_LOW: [i32; 96] = [0; 96];
static mut CANDIDATE_HIGH: [i32; 96] = [0; 96];
static mut PREVIOUS_SCORE: [i32; 96] = [0; 96];
static mut NEXT_SCORE: [i32; 96] = [0; 96];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(CANDIDATE_LOW).cast::<i32>(), 0, 96);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(CANDIDATE_HIGH).cast::<i32>(), 0, 96);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(PREVIOUS_SCORE).cast::<i32>(), 0, 96);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut piece: i32 = 0;
  while piece < 28 {
    reset_working_set();
    let mut item: i32 = 0;
    let mut beat: i32 = 0;
    while beat < 384 {
      let mut root: i32 = (((beat * 17) + ((beat / 5) * 3)) + (piece * 11)) % 12;
      let mut quality: i32 = ((beat / 7) + (piece * 11)) % 4;
      let mut phrase: i32 = beat % 16;
      item = 0;
      while item < 96 {
        let mut low: i32 = (39 + root) + (((item * 7) + (piece * 11)) % 25);
        let mut high: i32 = (low + 7) + (((quality * 71) + (item * 17)) % 22);
        let mut score: i32 = 1000000;
        if ((high - low) <= 22 && high < 92) {
          let mut local_cost: i32 = (((high / 3) + (low / 5)) + (quality * 17)) % 23;
          if (phrase == 15 && (item % 4) != 0) {
            local_cost = local_cost + 47;
          }
          if beat == 0 {
            score = local_cost;
          } else {
            let mut previous: i32 = 0;
            while previous < 96 {
              let mut lower_jump: i32 = low - CANDIDATE_LOW[(previous) as usize];
              let mut upper_jump: i32 = high - CANDIDATE_HIGH[(previous) as usize];
              if lower_jump < 0 {
                lower_jump = 0 - lower_jump;
              }
              if upper_jump < 0 {
                upper_jump = 0 - upper_jump;
              }
              let mut step: i32 = ((PREVIOUS_SCORE[(previous) as usize] + (3 * lower_jump)) + (5 * upper_jump)) + local_cost;
              if ((lower_jump + upper_jump) < 21 && step < score) {
                score = step;
              }
              previous = previous + 1;
            }
          }
        }
        NEXT_SCORE[(item) as usize] = score;
        item = item + 1;
      }
      let mut best: i32 = 1000000;
      item = 0;
      while item < 96 {
        CANDIDATE_LOW[(item) as usize] = (39 + root) + (((item * 7) + (piece * 11)) % 25);
        CANDIDATE_HIGH[(item) as usize] = (CANDIDATE_LOW[(item) as usize] + 7) + (((quality * 71) + (item * 17)) % 22);
        PREVIOUS_SCORE[(item) as usize] = NEXT_SCORE[(item) as usize];
        if NEXT_SCORE[(item) as usize] < best {
          best = NEXT_SCORE[(item) as usize];
        }
        item = item + 1;
      }
      digest = mix(digest, best);
      beat = beat + 1;
    }
    piece = piece + 1;
  }
  return digest;
}
