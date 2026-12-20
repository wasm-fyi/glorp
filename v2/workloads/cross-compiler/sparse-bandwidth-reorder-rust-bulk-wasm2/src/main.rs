#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut HEAD_EDGE: [i32; 384] = [0; 384];
static mut EDGE_NEXT: [i32; 3072] = [0; 3072];
static mut TARGET_NODE: [i32; 3072] = [0; 3072];
static mut DEGREES: [i32; 384] = [0; 384];
static mut ORDER_ID: [i32; 384] = [0; 384];
static mut QUEUE: [i32; 384] = [0; 384];
static mut CANDIDATES: [i32; 384] = [0; 384];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut mesh_case: i32 = 0;
  while mesh_case < 24 {
    core::ptr::write_bytes((&raw mut HEAD_EDGE).cast::<u8>(), 0, (384 * 4) as usize);
    core::ptr::write_bytes((&raw mut DEGREES).cast::<u8>(), 0, (384 * 4) as usize);
    core::ptr::write_bytes((&raw mut ORDER_ID).cast::<u8>(), 255, (384 * 4) as usize);
    let mut vertex: i32 = 384;
    let mut edge: i32 = 0;
    vertex = 0;
    while vertex < 384 {
      let mut side_no: i32 = 0;
      while side_no < 3 {
        let mut destination: i32 = ((vertex + 1) + ((((vertex * (side_no + 7)) + (mesh_case * 13)) + (side_no * 17)) % 79)) % 384;
        if side_no == 0 {
          destination = (vertex + 1) % 384;
        }
        TARGET_NODE[(edge) as usize] = destination;
        EDGE_NEXT[(edge) as usize] = HEAD_EDGE[(vertex) as usize];
        HEAD_EDGE[(vertex) as usize] = edge + 1;
        TARGET_NODE[(edge + 1) as usize] = vertex;
        EDGE_NEXT[(edge + 1) as usize] = HEAD_EDGE[(destination) as usize];
        HEAD_EDGE[(destination) as usize] = edge + 2;
        DEGREES[(vertex) as usize] = DEGREES[(vertex) as usize] + 1;
        DEGREES[(destination) as usize] = DEGREES[(destination) as usize] + 1;
        edge = edge + 2;
        side_no = side_no + 1;
      }
      vertex = vertex + 1;
    }
    let mut root: i32 = 0;
    vertex = 1;
    while vertex < 384 {
      if DEGREES[(vertex) as usize] < DEGREES[(root) as usize] {
        root = vertex;
      }
      vertex = vertex + 1;
    }
    let mut read_index: i32 = 0;
    let mut write_index: i32 = 1;
    ORDER_ID[(root) as usize] = 0;
    QUEUE[(0) as usize] = root;
    while read_index < write_index {
      vertex = QUEUE[(read_index) as usize];
      edge = HEAD_EDGE[(vertex) as usize];
      let mut candidate_count: i32 = 0;
      while edge > 0 {
        let mut neighbor: i32 = TARGET_NODE[(edge - 1) as usize];
        if ORDER_ID[(neighbor) as usize] < 0 {
          ORDER_ID[(neighbor) as usize] = 0;
          let mut position: i32 = candidate_count;
          let mut key: i32 = (DEGREES[(neighbor) as usize] * 384) + neighbor;
          let mut sorting: i32 = 1;
          while (position > 0 && sorting > 0) {
            let mut previous_id: i32 = CANDIDATES[(position - 1) as usize];
            if ((DEGREES[(previous_id) as usize] * 384) + previous_id) > key {
              CANDIDATES[(position) as usize] = previous_id;
              position = position - 1;
            } else {
              sorting = 0;
            }
          }
          CANDIDATES[(position) as usize] = neighbor;
          candidate_count = candidate_count + 1;
        }
        edge = EDGE_NEXT[(edge - 1) as usize];
      }
      let mut i: i32 = 0;
      while i < candidate_count {
        let mut neighbor: i32 = CANDIDATES[(i) as usize];
        ORDER_ID[(neighbor) as usize] = write_index;
        QUEUE[(write_index) as usize] = neighbor;
        write_index = write_index + 1;
        i = i + 1;
      }
      read_index = read_index + 1;
    }
    let mut prior_width: i32 = 0;
    let mut reordered_width: i32 = 0;
    let mut distance_sum: i32 = 0;
    vertex = 0;
    while vertex < 384 {
      edge = HEAD_EDGE[(vertex) as usize];
      while edge > 0 {
        let mut neighbor: i32 = TARGET_NODE[(edge - 1) as usize];
        let mut old_delta: i32 = vertex - neighbor;
        let mut new_delta: i32 = ORDER_ID[(vertex) as usize] - ORDER_ID[(neighbor) as usize];
        if old_delta < 0 {
          old_delta = 0 - old_delta;
        }
        if new_delta < 0 {
          new_delta = 0 - new_delta;
        }
        if old_delta > prior_width {
          prior_width = old_delta;
        }
        if new_delta > reordered_width {
          reordered_width = new_delta;
        }
        distance_sum = distance_sum + new_delta;
        edge = EDGE_NEXT[(edge - 1) as usize];
      }
      vertex = vertex + 1;
    }
    digest = mix(digest, prior_width);
    digest = mix(digest, reordered_width);
    digest = mix(digest, distance_sum);
    mesh_case = mesh_case + 1;
  }
  return digest;
}
