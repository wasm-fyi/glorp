#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut NODE_A: [i32; 768] = [0; 768];
static mut NODE_B: [i32; 768] = [0; 768];
static mut GATE_KIND: [i32; 768] = [0; 768];
static mut LEVELS: [i32; 768] = [0; 768];
static mut PREVIOUS: [i32; 768] = [0; 768];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut board: i32 = 0;
  while board < 24 {
    let mut node_id: i32 = 0;
    while node_id < 768 {
      PREVIOUS[(node_id) as usize] = 2;
      if node_id >= 32 {
        NODE_A[(node_id) as usize] = (((node_id * 17) + ((node_id / 31) * 73)) + (board * 19)) % node_id;
        NODE_B[(node_id) as usize] = (((node_id * 71) + ((node_id / 17) * 31)) + (board * 43)) % node_id;
        GATE_KIND[(node_id) as usize] = ((node_id * 17) + (board * 13)) % 5;
      }
      node_id = node_id + 1;
    }
    let mut pattern: i32 = 0;
    while pattern < 96 {
      node_id = 0;
      while node_id < 32 {
        let mut seed: i32 = (((node_id * 13) + (pattern * (31 + (node_id % 7)))) + (board * 19)) % 43;
        LEVELS[(node_id) as usize] = seed % 2;
        if seed < 7 {
          LEVELS[(node_id) as usize] = 2;
        }
        node_id = node_id + 1;
      }
      while node_id < 768 {
        let mut i: i32 = NODE_A[(node_id) as usize];
        let mut j: i32 = NODE_B[(node_id) as usize];
        let mut a: i32 = LEVELS[(i) as usize];
        let mut b: i32 = LEVELS[(j) as usize];
        let mut op: i32 = GATE_KIND[(node_id) as usize];
        let mut value: i32 = 2;
        if op == 0 {
          if (a == 0 || b == 0) {
            value = 0;
          } else if (a == 1 && b == 1) {
            value = 1;
          }
        } else if op == 1 {
          if (a == 1 || b == 1) {
            value = 1;
          } else if (a == 0 && b == 0) {
            value = 0;
          }
        } else if op == 2 {
          if (a < 2 && b < 2) {
            value = (a + b) % 2;
          }
        } else if op == 3 {
          if a < 2 {
            value = 1 - a;
          }
        } else {
          if a == b {
            value = a;
          }
        }
        LEVELS[(node_id) as usize] = value;
        if (node_id >= 704 && value != PREVIOUS[(node_id) as usize]) {
          digest = mix(digest, ((node_id * 3) + value));
        }
        PREVIOUS[(node_id) as usize] = value;
        node_id = node_id + 1;
      }
      digest = mix(digest, pattern);
      pattern = pattern + 1;
    }
    board = board + 1;
  }
  return digest;
}
