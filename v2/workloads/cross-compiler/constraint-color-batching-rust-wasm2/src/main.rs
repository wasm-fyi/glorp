#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut INCIDENT: [i32; 1536] = [0; 1536];
static mut INCIDENCE_NEXT: [i32; 3072] = [0; 3072];
static mut INCIDENCE_ITEM: [i32; 3072] = [0; 3072];
static mut FORBIDDEN: [i32; 128] = [0; 128];
static mut BATCH_COLOR: [i32; 1536] = [0; 1536];

#[inline(never)]
unsafe fn reset_working_set() {
    core::ptr::write_bytes(core::ptr::addr_of_mut!(INCIDENT).cast::<i32>(), 0, 1536);
}

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scene: i32 = 0;
  while scene < 32 {
    reset_working_set();
    let mut node_id: i32 = 1536;
    let mut color: i32 = 0;
    while color < 128 {
      FORBIDDEN[(color) as usize] = 0;
      color = color + 1;
    }
    let mut edge: i32 = 0;
    while edge < 1536 {
      let mut first: i32 = (((edge * 71) + ((edge / 11) * 47)) + (scene * 29)) % 1536;
      let mut second: i32 = ((first + 1) + (((edge * 31) + (scene * 17)) % 53)) % 1536;
      let mut side_id: i32 = 0;
      while side_id < 2 {
        node_id = first;
        if side_id == 1 {
          node_id = second;
        }
        let mut item: i32 = INCIDENT[(node_id) as usize];
        while item > 0 {
          let mut prev: i32 = INCIDENCE_ITEM[(item - 1) as usize];
          color = BATCH_COLOR[(prev) as usize];
          FORBIDDEN[(color) as usize] = edge + 1;
          item = INCIDENCE_NEXT[(item - 1) as usize];
        }
        side_id = side_id + 1;
      }
      color = 0;
      while FORBIDDEN[(color) as usize] == (edge + 1) {
        color = color + 1;
      }
      BATCH_COLOR[(edge) as usize] = color;
      let mut base: i32 = 2 * edge;
      INCIDENCE_ITEM[(base) as usize] = edge;
      INCIDENCE_ITEM[(base + 1) as usize] = edge;
      INCIDENCE_NEXT[(base) as usize] = INCIDENT[(first) as usize];
      INCIDENCE_NEXT[(base + 1) as usize] = INCIDENT[(second) as usize];
      INCIDENT[(first) as usize] = base + 1;
      INCIDENT[(second) as usize] = base + 2;
      digest = mix(digest, color);
      edge = edge + 1;
    }
    scene = scene + 1;
  }
  return digest;
}
