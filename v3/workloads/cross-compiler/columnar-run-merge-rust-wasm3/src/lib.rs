#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut RUN_KEY: [i32; 4096] = [0; 4096];
static mut RUN_AMOUNT: [i32; 4096] = [0; 4096];
static mut CURSORS: [i32; 16] = [0; 16];
static mut WINNERS: [i32; 32] = [0; 32];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut day: i32 = 0;
  while day < 24 {
    let mut run_id: i32 = 0;
    while run_id < 16 {
      let mut timestamp: i32 = ((run_id * 19) + (day * 13)) % 59;
      let mut index: i32 = 0;
      while index < 256 {
        timestamp = timestamp + (((((run_id * 37) + (index * 97)) + (day * 71)) + ((index / 19) * 13)) % 9);
        let mut offset: i32 = (run_id * 256) + index;
        RUN_KEY[(offset) as usize] = timestamp;
        RUN_AMOUNT[(offset) as usize] = ((((run_id * 19) + (index * 23)) + (day * 17)) % 101) + 1;
        index = index + 1;
      }
      CURSORS[(run_id) as usize] = 0;
      WINNERS[(16 + run_id) as usize] = run_id;
      run_id = run_id + 1;
    }
    let mut node_id: i32 = 15;
    while node_id > 0 {
      let mut left: i32 = WINNERS[(2 * node_id) as usize];
      let mut right: i32 = WINNERS[((2 * node_id) + 1) as usize];
      let mut candidate: i32 = right;
      if RUN_KEY[(256 * left) as usize] <= RUN_KEY[(256 * right) as usize] {
        candidate = left;
      }
      WINNERS[(node_id) as usize] = candidate;
      node_id = node_id - 1;
    }
    let mut last_key: i32 = 16384;
    let mut quantity: i32 = 0;
    let mut input_count: i32 = 0;
    while input_count < 4096 {
      run_id = WINNERS[(1) as usize];
      let mut cursor: i32 = CURSORS[(run_id) as usize];
      let mut offset: i32 = (run_id * 256) + cursor;
      let mut key: i32 = RUN_KEY[(offset) as usize];
      if key != last_key {
        if quantity > 0 {
          digest = mix(digest, last_key);
          digest = mix(digest, quantity);
        }
        last_key = key;
        quantity = 0;
      }
      quantity = quantity + RUN_AMOUNT[(offset) as usize];
      digest = mix(digest, run_id);
      CURSORS[(run_id) as usize] = cursor + 1;
      node_id = (16 + run_id) / 2;
      while node_id > 0 {
        let mut left: i32 = WINNERS[(2 * node_id) as usize];
        let mut right: i32 = WINNERS[((2 * node_id) + 1) as usize];
        let mut left_key: i32 = 16384;
        let mut right_key: i32 = 16384;
        let mut front: i32 = CURSORS[(left) as usize];
        if front < 256 {
          left_key = RUN_KEY[((256 * left) + front) as usize];
        }
        front = CURSORS[(right) as usize];
        if front < 256 {
          right_key = RUN_KEY[((256 * right) + front) as usize];
        }
        let mut candidate: i32 = right;
        if left_key <= right_key {
          candidate = left;
        }
        WINNERS[(node_id) as usize] = candidate;
        node_id = node_id / 2;
      }
      input_count = input_count + 1;
    }
    digest = mix(digest, last_key);
    digest = mix(digest, quantity);
    day = day + 1;
  }
  return digest;
}
