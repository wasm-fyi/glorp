#![no_std]
#![allow(unused_mut, unused_parens)]

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

static mut CONSUMERS: [i32; 3072] = [0; 3072];
static mut EDGE_NEXT: [i32; 3072] = [0; 3072];
static mut HEAD_OUT: [i32; 1024] = [0; 1024];
static mut INDEGREE: [i32; 1024] = [0; 1024];
static mut EARLIEST: [i32; 1024] = [0; 1024];
static mut DURATIONS: [i32; 1024] = [0; 1024];
static mut PENDING: [i32; 1024] = [0; 1024];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut scene: i32 = 0;
  while scene < 32 {
    core::ptr::write_bytes((&raw mut HEAD_OUT).cast::<u8>(), 0, (1024 * 4) as usize);
    core::ptr::write_bytes((&raw mut INDEGREE).cast::<u8>(), 0, (1024 * 4) as usize);
    core::ptr::write_bytes((&raw mut EARLIEST).cast::<u8>(), 0, (1024 * 4) as usize);
    let mut pass_id: i32 = 0;
    while pass_id < 1024 {
      DURATIONS[(pass_id) as usize] = 1 + ((((pass_id * 19) + ((pass_id / 17) * 31)) + (scene * 13)) % 57);
      pass_id = pass_id + 1;
    }
    let mut edge: i32 = 0;
    pass_id = 1;
    while pass_id < 1024 {
      let mut count: i32 = 1 + (((pass_id * 31) + (scene * 11)) % 3);
      let mut j: i32 = 0;
      while j < count {
        let mut producer: i32 = (((pass_id * (19 + j)) + (scene * (13 + (j * 19)))) + ((pass_id / 31) * 11)) % pass_id;
        CONSUMERS[(edge) as usize] = pass_id;
        EDGE_NEXT[(edge) as usize] = HEAD_OUT[(producer) as usize];
        HEAD_OUT[(producer) as usize] = edge + 1;
        INDEGREE[(pass_id) as usize] = INDEGREE[(pass_id) as usize] + 1;
        edge = edge + 1;
        j = j + 1;
      }
      pass_id = pass_id + 1;
    }
    let mut read_index: i32 = 0;
    let mut write_index: i32 = 1;
    PENDING[(0) as usize] = 0;
    while read_index < write_index {
      pass_id = PENDING[(read_index) as usize];
      edge = HEAD_OUT[(pass_id) as usize];
      let mut finish: i32 = EARLIEST[(pass_id) as usize] + DURATIONS[(pass_id) as usize];
      while edge > 0 {
        let mut consumer: i32 = CONSUMERS[(edge - 1) as usize];
        if finish > EARLIEST[(consumer) as usize] {
          EARLIEST[(consumer) as usize] = finish;
        }
        INDEGREE[(consumer) as usize] = INDEGREE[(consumer) as usize] - 1;
        if INDEGREE[(consumer) as usize] == 0 {
          PENDING[(write_index) as usize] = consumer;
          write_index = write_index + 1;
        }
        edge = EDGE_NEXT[(edge - 1) as usize];
      }
      read_index = read_index + 1;
    }
    pass_id = 0;
    while pass_id < 1024 {
      digest = mix(digest, EARLIEST[(pass_id) as usize]);
      pass_id = pass_id + 1;
    }
    digest = mix(digest, write_index);
    scene = scene + 1;
  }
  return digest;
}
