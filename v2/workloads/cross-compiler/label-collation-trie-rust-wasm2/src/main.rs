#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut CHILDREN: [i32; 131072] = [0; 131072];
static mut COUNTS: [i32; 8192] = [0; 8192];
static mut LETTERS: [i32; 15] = [0; 15];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(CHILDREN).cast::<i32>(), 0, 131072);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut depot: i32 = 0;
  while depot < 12 {
    reset_working_set();
    let mut pos: i32 = 131072;
    let mut item: i32 = 0;
    let mut next_node: i32 = 1;
    while item < 512 {
      let mut length: i32 = 5 + (((item * 17) + depot) % 8);
      pos = 0;
      while pos < length {
        let mut symbol: i32 = (((((item / 11) * (pos + 7)) * 13) + (item * (19 + pos))) + (depot * 5)) % 16;
        if pos < 3 {
          symbol = (((item / 19) * (pos + 7)) + (depot * 3)) % 16;
        }
        LETTERS[(pos) as usize] = symbol;
        pos = pos + 1;
      }
      let mut node_id: i32 = 0;
      pos = 0;
      while pos < length {
        let mut edge: i32 = (node_id * 16) + LETTERS[(pos) as usize];
        let mut child: i32 = CHILDREN[(edge) as usize];
        if child == 0 {
          child = next_node;
          next_node = next_node + 1;
          CHILDREN[(edge) as usize] = child;
          COUNTS[(child) as usize] = 0;
        }
        COUNTS[(child) as usize] = COUNTS[(child) as usize] + 1;
        node_id = child;
        pos = pos + 1;
      }
      node_id = 0;
      pos = 0;
      while pos < (length - 2) {
        node_id = CHILDREN[((node_id * 16) + LETTERS[(pos) as usize]) as usize];
        digest = mix(digest, COUNTS[(node_id) as usize]);
        pos = pos + 1;
      }
      item = item + 1;
    }
    digest = mix(digest, next_node);
    depot = depot + 1;
  }
  return digest;
}
