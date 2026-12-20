#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut WEIGHTS: [i32; 128] = [0; 128];
static mut PARENT_NODE: [i32; 128] = [0; 128];
static mut LEFT_CHILD: [i32; 128] = [0; 128];
static mut RIGHT_CHILD: [i32; 128] = [0; 128];
static mut ACTIVE: [i32; 128] = [0; 128];
static mut PATH_BITS: [i32; 64] = [0; 64];
static mut SYMBOLS: [i32; 1024] = [0; 1024];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(ACTIVE).cast::<i32>(), 0, 128);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(WEIGHTS).cast::<i32>(), 0, 128);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(PARENT_NODE).cast::<i32>(), 0, 128);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut segment: i32 = 0;
  while segment < 30 {
    reset_working_set();
    let mut i: i32 = 128;
    i = 0;
    while i < 1024 {
      let mut symbol: i32 = (((i * 71) + (segment * 17)) + ((i / 19) * 13)) % 64;
      if (i % 7) < 4 {
        symbol = (((i * 3) + (segment * 11)) + ((i / 13) * 17)) % 19;
      }
      SYMBOLS[(i) as usize] = symbol;
      WEIGHTS[(symbol) as usize] = WEIGHTS[(symbol) as usize] + 1;
      ACTIVE[(symbol) as usize] = 1;
      i = i + 1;
    }
    let mut used: i32 = 64;
    let mut creating: i32 = 1;
    let mut root: i32 = 0;
    while creating > 0 {
      let mut first: i32 = 128;
      let mut second: i32 = 128;
      let mut first_cost: i32 = 2048;
      let mut second_cost: i32 = 2048;
      i = 0;
      while i < used {
        if ACTIVE[(i) as usize] == 1 {
          let mut cost: i32 = WEIGHTS[(i) as usize];
          if cost < first_cost {
            second_cost = first_cost;
            second = first;
            first_cost = cost;
            first = i;
          } else if cost < second_cost {
            second_cost = cost;
            second = i;
          }
        }
        i = i + 1;
      }
      if second == 128 {
        creating = 0;
        root = first;
      } else {
        WEIGHTS[(used) as usize] = first_cost + second_cost;
        PARENT_NODE[(first) as usize] = used;
        PARENT_NODE[(second) as usize] = used;
        LEFT_CHILD[(used) as usize] = first;
        RIGHT_CHILD[(used) as usize] = second;
        ACTIVE[(first) as usize] = 0;
        ACTIVE[(second) as usize] = 0;
        ACTIVE[(used) as usize] = 1;
        used = used + 1;
      }
    }
    let mut bit_count: i32 = 0;
    i = 0;
    while i < 1024 {
      let mut symbol: i32 = SYMBOLS[(i) as usize];
      let mut depth: i32 = 0;
      let mut node_id: i32 = symbol;
      while node_id != root {
        let mut parent: i32 = PARENT_NODE[(node_id) as usize];
        let mut branch: i32 = 0;
        if RIGHT_CHILD[(parent) as usize] == node_id {
          branch = 1;
        }
        PATH_BITS[(depth) as usize] = branch;
        depth = depth + 1;
        node_id = parent;
      }
      bit_count = bit_count + depth;
      node_id = root;
      while depth > 0 {
        depth = depth - 1;
        if PATH_BITS[(depth) as usize] == 0 {
          node_id = LEFT_CHILD[(node_id) as usize];
        } else {
          node_id = RIGHT_CHILD[(node_id) as usize];
        }
      }
      digest = mix(digest, node_id);
      i = i + 1;
    }
    digest = mix(digest, bit_count);
    segment = segment + 1;
  }
  return digest;
}
