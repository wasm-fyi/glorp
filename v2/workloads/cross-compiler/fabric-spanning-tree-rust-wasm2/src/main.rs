#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut HEAD_WEIGHT: [i32; 257] = [0; 257];
static mut NEXT_EDGE: [i32; 3073] = [0; 3073];
static mut FROM_NODE: [i32; 3073] = [0; 3073];
static mut TO_NODE: [i32; 3073] = [0; 3073];
static mut LEADER: [i32; 512] = [0; 512];
static mut SIZE_GROUP: [i32; 512] = [0; 512];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(HEAD_WEIGHT).cast::<i32>(), 0, 257);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut district: i32 = 0;
  while district < 24 {
    reset_working_set();
    let mut weight: i32 = 257;
    let mut node_id: i32 = 0;
    while node_id < 512 {
      LEADER[(node_id) as usize] = node_id;
      SIZE_GROUP[(node_id) as usize] = 1;
      node_id = node_id + 1;
    }
    let mut edge: i32 = 1;
    while edge <= 3072 {
      let mut from_id: i32 = (((edge * 31) + ((edge / 19) * 71)) + (district * 43)) % 512;
      let mut to_id: i32 = ((from_id + 1) + (((edge * 173) + (district * 13)) % 511)) % 512;
      weight = 1 + ((((edge * 97) + ((edge / 37) * 29)) + (district * 137)) % 256);
      if edge <= 512 {
        from_id = edge - 1;
        to_id = edge % 512;
      }
      FROM_NODE[(edge) as usize] = from_id;
      TO_NODE[(edge) as usize] = to_id;
      NEXT_EDGE[(edge) as usize] = HEAD_WEIGHT[(weight) as usize];
      HEAD_WEIGHT[(weight) as usize] = edge;
      edge = edge + 1;
    }
    let mut connected: i32 = 0;
    let mut total: i32 = 0;
    weight = 1;
    while (weight < 257 && connected < 511) {
      edge = HEAD_WEIGHT[(weight) as usize];
      while (edge > 0 && connected < 511) {
        let mut a: i32 = FROM_NODE[(edge) as usize];
        let mut b: i32 = TO_NODE[(edge) as usize];
        while LEADER[(a) as usize] != a {
          let mut prior: i32 = LEADER[(a) as usize];
          LEADER[(a) as usize] = LEADER[(prior) as usize];
          a = LEADER[(a) as usize];
        }
        while LEADER[(b) as usize] != b {
          let mut prior: i32 = LEADER[(b) as usize];
          LEADER[(b) as usize] = LEADER[(prior) as usize];
          b = LEADER[(b) as usize];
        }
        if a != b {
          if SIZE_GROUP[(a) as usize] < SIZE_GROUP[(b) as usize] {
            let mut swap: i32 = a;
            a = b;
            b = swap;
          }
          LEADER[(b) as usize] = a;
          SIZE_GROUP[(a) as usize] = SIZE_GROUP[(a) as usize] + SIZE_GROUP[(b) as usize];
          connected = connected + 1;
          total = total + weight;
        }
        edge = NEXT_EDGE[(edge) as usize];
      }
      weight = weight + 1;
    }
    digest = mix(digest, total);
    digest = mix(digest, connected);
    district = district + 1;
  }
  return digest;
}
