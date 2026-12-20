#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut INSTRUCTIONS: [i32; 9] = [0; 9];
static mut STACK_STATE: [i32; 9] = [0; 9];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Interprets signed comparisons and nullable three-valued predicates over batched observation records.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut query_id: i32 = 0;
  while query_id < 42 {
    INSTRUCTIONS[(0) as usize] = 0;
    INSTRUCTIONS[(1) as usize] = 1;
    INSTRUCTIONS[(2) as usize] = 4 + (query_id % 2);
    INSTRUCTIONS[(3) as usize] = 2;
    INSTRUCTIONS[(4) as usize] = 3;
    INSTRUCTIONS[(5) as usize] = 5 - (query_id % 2);
    INSTRUCTIONS[(6) as usize] = 4 + ((query_id / 2) % 2);
    INSTRUCTIONS[(7) as usize] = 6;
    INSTRUCTIONS[(8) as usize] = 6 + (query_id % 2);
    let mut row: i32 = 0;
    let mut matches: i32 = 0;
    let mut nulls: i32 = 0;
    while row < 4096 {
      let mut index: i32 = 0;
      let mut depth: i32 = 0;
      while index < 9 {
        let mut opcode: i32 = INSTRUCTIONS[(index) as usize];
        if opcode < 4 {
          let mut sample: i32 = (((row * (53 + (opcode * 11))) + ((row / 19) * 17)) + (query_id * 23)) % 251;
          let mut missing: i32 = ((row * (31 + (opcode * 4))) + (query_id * 13)) % 37;
          let mut limit: i32 = 61 + (((query_id * 11) + (opcode * 31)) % 119);
          let mut value: i32 = 2;
          if missing > 4 {
            value = 0;
            if sample > limit {
              value = 1;
            }
          }
          STACK_STATE[(depth) as usize] = value;
          depth = depth + 1;
        } else if opcode < 6 {
          let mut left: i32 = STACK_STATE[(depth - 2) as usize];
          let mut right: i32 = STACK_STATE[(depth - 1) as usize];
          let mut value: i32 = 2;
          if opcode == 4 {
            if (left == 0 || right == 0) {
              value = 0;
            } else if (left == 1 && right == 1) {
              value = 1;
            }
          } else {
            if (left == 1 || right == 1) {
              value = 1;
            } else if (left == 0 && right == 0) {
              value = 0;
            }
          }
          depth = depth - 1;
          STACK_STATE[(depth - 1) as usize] = value;
        } else if opcode == 6 {
          let mut value: i32 = STACK_STATE[(depth - 1) as usize];
          if value < 2 {
            STACK_STATE[(depth - 1) as usize] = 1 - value;
          }
        } else {
          let mut value: i32 = STACK_STATE[(depth - 1) as usize];
          if value == 2 {
            STACK_STATE[(depth - 1) as usize] = 0;
          }
        }
        let mut observed: i32 = STACK_STATE[(0) as usize];
        if index == 8 {
          if observed == 1 {
            matches = matches + 1;
            digest = mix(digest, row);
          } else if observed == 2 {
            nulls = nulls + 1;
          }
        }
        index = index + 1;
      }
      row = row + 1;
    }
    digest = mix(digest, matches);
    digest = mix(digest, nulls);
    query_id = query_id + 1;
  }
  return digest;
}
