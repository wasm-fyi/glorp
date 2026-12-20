#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut RESIDUAL: [i32; 2304] = [0; 2304];
static mut QUEUE: [i32; 48] = [0; 48];
static mut PARENT_NODE: [i32; 48] = [0; 48];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(RESIDUAL).cast::<i32>(), 0, 2304);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut network: i32 = 0;
  while network < 25 {
    reset_working_set();
    let mut i: i32 = 2304;
    let mut node_id: i32 = 1;
    while node_id < 47 {
      if node_id < 13 {
        RESIDUAL[(node_id) as usize] = 6 + (((node_id * 19) + (network * 23)) % 37);
      }
      if node_id > 34 {
        RESIDUAL[((node_id * 48) + 47) as usize] = 9 + (((node_id * 43) + (network * 11)) % 29);
      }
      let mut target: i32 = node_id + 1;
      while target < 47 {
        if (((((node_id * 31) + (target * 19)) + (network * 11)) % 83) < 11 || target == (node_id + 1)) {
          RESIDUAL[((node_id * 48) + target) as usize] = 1 + ((((node_id * 13) + (target * 29)) + (network * 37)) % 24);
        }
        target = target + 1;
      }
      node_id = node_id + 1;
    }
    let mut total: i32 = 0;
    let mut searching: i32 = 1;
    while searching > 0 {
      i = 0;
      while i < 48 {
        PARENT_NODE[(i) as usize] = (-1);
        i = i + 1;
      }
      PARENT_NODE[(0) as usize] = 0;
      QUEUE[(0) as usize] = 0;
      let mut read_index: i32 = 0;
      let mut write_index: i32 = 1;
      while (read_index < write_index && PARENT_NODE[(47) as usize] < 0) {
        node_id = QUEUE[(read_index) as usize];
        let mut target: i32 = 0;
        while target < 48 {
          if (PARENT_NODE[(target) as usize] < 0 && RESIDUAL[((node_id * 48) + target) as usize] > 0) {
            PARENT_NODE[(target) as usize] = node_id;
            QUEUE[(write_index) as usize] = target;
            write_index = write_index + 1;
          }
          target = target + 1;
        }
        read_index = read_index + 1;
      }
      if PARENT_NODE[(47) as usize] < 0 {
        searching = 0;
      } else {
        let mut water: i32 = 1000;
        node_id = 47;
        while node_id > 0 {
          let mut from_id: i32 = PARENT_NODE[(node_id) as usize];
          let mut capacity: i32 = RESIDUAL[((from_id * 48) + node_id) as usize];
          if capacity < water {
            water = capacity;
          }
          node_id = from_id;
        }
        node_id = 47;
        while node_id > 0 {
          let mut from_id: i32 = PARENT_NODE[(node_id) as usize];
          let mut forward_index: i32 = (from_id * 48) + node_id;
          let mut reverse_index: i32 = (node_id * 48) + from_id;
          RESIDUAL[(forward_index) as usize] = RESIDUAL[(forward_index) as usize] - water;
          RESIDUAL[(reverse_index) as usize] = RESIDUAL[(reverse_index) as usize] + water;
          node_id = from_id;
        }
        total = total + water;
      }
    }
    digest = mix(digest, total);
    network = network + 1;
  }
  return digest;
}
