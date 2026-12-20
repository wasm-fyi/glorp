#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut HEADS: [i32; 8] = [0; 8];
static mut TAILS: [i32; 8] = [0; 8];
static mut TASK_IDS: [i32; 8192] = [0; 8192];
static mut COMPLETED: [i32; 8] = [0; 8];
static mut BUSY_UNTIL: [i32; 8] = [0; 8];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut execution: i32 = 0;
  while execution < 28 {
    let mut worker: i32 = 0;
    while worker < 8 {
      HEADS[(worker) as usize] = 0;
      TAILS[(worker) as usize] = 0;
      COMPLETED[(worker) as usize] = 0;
      BUSY_UNTIL[(worker) as usize] = 0;
      worker = worker + 1;
    }
    let mut next_task: i32 = 1;
    let mut tick_index: i32 = 0;
    let mut total: i32 = 0;
    let mut stolen: i32 = 0;
    while tick_index < 2048 {
      if ((tick_index % 11) == 0 && next_task < 900) {
        worker = ((tick_index * 71) + (execution * 13)) % 8;
        let mut tail_pos: i32 = TAILS[(worker) as usize];
        TASK_IDS[((worker * 1024) + tail_pos) as usize] = next_task;
        TAILS[(worker) as usize] = tail_pos + 1;
        next_task = next_task + 1;
      }
      worker = 0;
      while worker < 8 {
        if tick_index >= BUSY_UNTIL[(worker) as usize] {
          let mut job: i32 = 0;
          if HEADS[(worker) as usize] < TAILS[(worker) as usize] {
            let mut tail_pos: i32 = TAILS[(worker) as usize] - 1;
            job = TASK_IDS[((worker * 1024) + tail_pos) as usize];
            TAILS[(worker) as usize] = tail_pos;
          } else {
            let mut offset: i32 = 1;
            while (offset < 8 && job == 0) {
              let mut victim: i32 = (worker + offset) % 8;
              if (TAILS[(victim) as usize] - HEADS[(victim) as usize]) > 1 {
                let mut head_pos: i32 = HEADS[(victim) as usize];
                job = TASK_IDS[((victim * 1024) + head_pos) as usize];
                HEADS[(victim) as usize] = head_pos + 1;
                stolen = stolen + 1;
              }
              offset = offset + 1;
            }
          }
          if job > 0 {
            let mut duration: i32 = 1 + (((job * 71) + (execution * 37)) % 19);
            BUSY_UNTIL[(worker) as usize] = tick_index + duration;
            if ((((job * 31) + execution) % 7) < 3 && next_task < 898) {
              let mut tail_pos: i32 = TAILS[(worker) as usize];
              TASK_IDS[((worker * 1024) + tail_pos) as usize] = next_task;
              TASK_IDS[(((worker * 1024) + tail_pos) + 1) as usize] = next_task + 1;
              TAILS[(worker) as usize] = tail_pos + 2;
              next_task = next_task + 2;
            }
            COMPLETED[(worker) as usize] = COMPLETED[(worker) as usize] + duration;
            total = total + 1;
          }
        }
        worker = worker + 1;
      }
      tick_index = tick_index + 1;
    }
    digest = mix(digest, total);
    digest = mix(digest, stolen);
    worker = 0;
    while worker < 8 {
      digest = mix(digest, COMPLETED[(worker) as usize]);
      worker = worker + 1;
    }
    execution = execution + 1;
  }
  return digest;
}
