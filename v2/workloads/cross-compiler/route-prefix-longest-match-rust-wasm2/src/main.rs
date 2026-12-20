#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut BRANCH_ZERO: [i32; 8192] = [0; 8192];
static mut BRANCH_ONE: [i32; 8192] = [0; 8192];
static mut GATEWAY: [i32; 8192] = [0; 8192];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BRANCH_ZERO).cast::<i32>(), 0, 8192);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(BRANCH_ONE).cast::<i32>(), 0, 8192);
    core::ptr::write_bytes(core::ptr::addr_of_mut!(GATEWAY).cast::<i32>(), 0, 8192);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut zone: i32 = 0;
  while zone < 32 {
    reset_working_set();
    let mut index: i32 = 8192;
    let mut next_node: i32 = 2;
    let mut entry_id: i32 = 0;
    while entry_id < 432 {
      let mut address: i32 = (((entry_id * 9337) + ((entry_id / 17) * 9871)) + (zone * 9677)) % 65536;
      let mut length: i32 = 3 + ((((entry_id * 37) + ((entry_id / 23) * 19)) + (zone * 13)) % 14);
      let mut cursor: i32 = 1;
      let mut power: i32 = 32768;
      let mut depth: i32 = 0;
      while depth < length {
        let mut bit: i32 = (address / power) % 2;
        let mut child: i32 = BRANCH_ZERO[(cursor) as usize];
        if bit == 1 {
          child = BRANCH_ONE[(cursor) as usize];
        }
        if child == 0 {
          child = next_node;
          next_node = next_node + 1;
          if bit == 0 {
            BRANCH_ZERO[(cursor) as usize] = child;
          } else {
            BRANCH_ONE[(cursor) as usize] = child;
          }
        }
        cursor = child;
        power = power / 2;
        depth = depth + 1;
      }
      GATEWAY[(cursor) as usize] = 1 + (((entry_id * 113) + (zone * 71)) % 251);
      entry_id = entry_id + 1;
    }
    let mut query_id: i32 = 0;
    while query_id < 3072 {
      let mut address: i32 = (((query_id * 9311) + ((query_id / 19) * 673)) + (zone * 397)) % 65536;
      let mut depth: i32 = 0;
      let mut cursor: i32 = 1;
      let mut power: i32 = 32768;
      let mut selected: i32 = 0;
      let mut longest: i32 = 0;
      while (cursor > 0 && depth < 16) {
        let mut bit: i32 = (address / power) % 2;
        if bit == 0 {
          cursor = BRANCH_ZERO[(cursor) as usize];
        } else {
          cursor = BRANCH_ONE[(cursor) as usize];
        }
        depth = depth + 1;
        if cursor > 0 {
          if GATEWAY[(cursor) as usize] > 0 {
            selected = GATEWAY[(cursor) as usize];
            longest = depth;
          }
        }
        power = power / 2;
      }
      digest = mix(digest, ((selected * 32) + longest));
      query_id = query_id + 1;
    }
    zone = zone + 1;
  }
  return digest;
}
