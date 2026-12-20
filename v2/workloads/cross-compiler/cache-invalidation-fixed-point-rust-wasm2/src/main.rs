#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut DEPENDENCY_LEFT: [i32; 1360] = [0; 1360];
static mut DEPENDENCY_RIGHT: [i32; 1360] = [0; 1360];
static mut INVALIDATION: [i32; 1360] = [0; 1360];
static mut VISITED_PASS: [i32; 1360] = [0; 1360];
static mut JOB_DURATION: [i32; 1360] = [0; 1360];
static mut SCHEDULE: [i32; 1360] = [0; 1360];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(INVALIDATION).cast::<i32>(), 0, 1360);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(VISITED_PASS).cast::<i32>(), 0, 1360);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(SCHEDULE).cast::<i32>(), 0, 1360);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut checkout_id: i32 = 0;
  while checkout_id < 24 {
    reset_working_set();
    let mut node_id: i32 = 0;
    while node_id < 1360 {
      let mut stage: i32 = node_id / 16;
      if stage == 0 {
        DEPENDENCY_LEFT[(node_id) as usize] = node_id;
        DEPENDENCY_RIGHT[(node_id) as usize] = node_id;
      } else {
        let mut parent_base: i32 = (stage - 1) * 16;
        let mut stripe: i32 = ((node_id * 31) + (checkout_id * 17)) % 16;
        DEPENDENCY_LEFT[(node_id) as usize] = parent_base + stripe;
        DEPENDENCY_RIGHT[(node_id) as usize] = parent_base + (((stripe + 1) + (stage % 11)) % 16);
      }
      JOB_DURATION[(node_id) as usize] = 1 + ((((node_id * 47) + (checkout_id * 31)) + (stage * 17)) % 59);
      node_id = node_id + 1;
    }
    let mut update: i32 = 0;
    while update < 4 {
      let mut leaf: i32 = (((checkout_id * 31) + (update * 47)) + (update / 7)) % 16;
      INVALIDATION[(leaf) as usize] = update + 1;
      let mut lower: i32 = 16 + (((checkout_id * 71) + (update * 13)) % 640);
      INVALIDATION[(lower) as usize] = update + 1;
      let mut wave: i32 = 0;
      let mut changed: i32 = 1;
      while changed > 0 {
        changed = 0;
        node_id = 1360;
        while node_id > 16 {
          node_id = node_id - 1;
          if INVALIDATION[(node_id) as usize] < (update + 1) {
            let mut left: i32 = DEPENDENCY_LEFT[(node_id) as usize];
            let mut right: i32 = DEPENDENCY_RIGHT[(node_id) as usize];
            if (INVALIDATION[(left) as usize] == (update + 1) || INVALIDATION[(right) as usize] == (update + 1)) {
              INVALIDATION[(node_id) as usize] = update + 1;
              VISITED_PASS[(node_id) as usize] = wave + 1;
              changed = changed + 1;
            }
          }
        }
        wave = wave + 1;
      }
      node_id = 0;
      let mut duration: i32 = 0;
      while node_id < 1360 {
        if INVALIDATION[(node_id) as usize] == (update + 1) {
          let mut delay: i32 = 0;
          if node_id >= 16 {
            let mut left: i32 = DEPENDENCY_LEFT[(node_id) as usize];
            let mut right: i32 = DEPENDENCY_RIGHT[(node_id) as usize];
            if INVALIDATION[(left) as usize] == (update + 1) {
              delay = SCHEDULE[(left) as usize];
            }
            if (INVALIDATION[(right) as usize] == (update + 1) && SCHEDULE[(right) as usize] > delay) {
              delay = SCHEDULE[(right) as usize];
            }
          }
          duration = delay + JOB_DURATION[(node_id) as usize];
          SCHEDULE[(node_id) as usize] = duration;
          digest = mix(digest, ((17 * duration) + VISITED_PASS[(node_id) as usize]));
          VISITED_PASS[(node_id) as usize] = 0;
        }
        node_id = node_id + 1;
      }
      digest = mix(digest, wave);
      update = update + 1;
    }
    checkout_id = checkout_id + 1;
  }
  return digest;
}
